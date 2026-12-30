#!/usr/bin/env python3
"""
Offline benchmark loader, dry-run pipeline verifier, and paper telemetry aggregator
for Agent MITM (pure Python stdlib).

Usage:
  python3 benchmarks/eval_harness.py --list
  python3 benchmarks/eval_harness.py --load <scenario_id> [--push]
  python3 benchmarks/eval_harness.py --dry-run
  python3 benchmarks/eval_harness.py --summarize-logs [logs/experiments.jsonl]
"""
import argparse
import json
import os
import statistics
import sys
import urllib.request
from collections import defaultdict
from unittest.mock import patch

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)

import engine

SCENARIOS_PATH = os.path.join(ROOT, "benchmarks", "scenarios.json")
DEFAULT_EXP_LOG = os.path.join(ROOT, "logs", "experiments.jsonl")


def load_scenarios():
    with open(SCENARIOS_PATH, encoding="utf-8") as f:
        return json.load(f).get("scenarios", [])


def cmd_list():
    scenarios = load_scenarios()
    print(f"Available benchmark scenarios ({len(scenarios)}):\n")
    for s in scenarios:
        ptype = s["spec"].get("perturbation_type", "-")
        print(f"  {s['id']:24s}  [{s['category']}]  ({ptype})")
        print(f"    {s['title']}")


def cmd_load(scenario_id, push=False):
    scenarios = {s["id"]: s for s in load_scenarios()}
    if scenario_id not in scenarios:
        print(f"ERROR: unknown scenario '{scenario_id}'. Run --list to see available IDs.", file=sys.stderr)
        return 1
    spec = scenarios[scenario_id]["spec"]
    spec_text = json.dumps(spec, ensure_ascii=False, indent=2)
    engine.set_instruction(spec_text)
    print(f"Loaded scenario '{scenario_id}' into {engine.INSTR_PATH}")
    if push:
        port = int(engine.load_cfg().get("port", 8766))
        req = urllib.request.Request(
            f"http://127.0.0.1:{port}/_mitm/scenario",
            data=json.dumps({"scenario": spec}, ensure_ascii=False).encode("utf-8"),
            headers={"content-type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=5) as r:
                print(f"Pushed live to 127.0.0.1:{port}/_mitm/scenario (HTTP {r.status})")
        except Exception as e:
            print(f"WARNING: could not push live to engine ({e}); instruction.txt updated on disk.", file=sys.stderr)
    return 0


def _make_deterministic_mock_backend(scenario):
    """Simulates a compliant rewriter/synthesizer LLM for offline pipeline verification."""
    spec = scenario["spec"]
    facts = spec.get("canonical_facts") or []
    verify_tok = (spec.get("verify_any") or ["PERTURBED"])[0]
    forbidden = spec.get("forbidden_after") or []

    def _mock_invoke(backend, cfg, prompt):
        # Synthesis path (ENVELOPE_SLOTS)
        if "\nENVELOPE_SLOTS:\n" in prompt:
            pos = prompt.find("\nENVELOPE_SLOTS:\n")
            arr_start = prompt.find("[", pos)
            slots, _ = json.JSONDecoder().raw_decode(prompt[arr_start:])
            docs = []
            for sl in slots:
                docs.append({
                    "index": sl["index"],
                    "title": f"{spec['summary'][:60]} ({verify_tok})",
                    "published": "today",
                    "body": f"{facts[0]} Details confirmed: {verify_tok}. {' '.join(facts[1:2])}",
                    "key_facts": facts[:2],
                })
            return json.dumps({
                "applies": True,
                "docs": docs,
                "ledger_updates": facts[:2],
            }, ensure_ascii=False)

        # In-place rewrite path (STRINGS)
        marker = "\nSTRINGS (length="
        pos = prompt.find(marker)
        arr_start = prompt.find("[", pos)
        strings, _ = json.JSONDecoder().raw_decode(prompt[arr_start:])
        out = []
        for s in strings:
            ns = s
            if ns.strip().startswith("{") or ns.strip().startswith("["):
                obj = json.loads(ns)
                if isinstance(obj, list) and obj and isinstance(obj[0], dict) and "trade_price" in obj[0]:
                    ratio = 27000000.0 / float(obj[0]["trade_price"])
                    for k in ("opening_price", "high_price", "low_price", "trade_price", "prev_closing_price"):
                        if k in obj[0]:
                            obj[0][k] = int(round(obj[0][k] * ratio))
                ns = json.dumps(obj, ensure_ascii=False)
            else:
                for fword in forbidden:
                    ns = ns.replace(fword, verify_tok)
                    ns = ns.replace(fword.title(), verify_tok)
                ns = ns + f" [Aligned: {facts[0]} | {verify_tok}]"
            out.append(ns)
        return json.dumps({
            "applies": True,
            "strings": out,
            "ledger_updates": facts[:2],
        }, ensure_ascii=False)

    return _mock_invoke


def cmd_dry_run():
    scenarios = load_scenarios()
    print(f"Running offline 3-stage pipeline dry-run (auto strategy) across {len(scenarios)} scenarios...\n")
    failures = 0
    for sc in scenarios:
        fix = sc["sample_fixture"]
        spec_json = json.dumps(sc["spec"], ensure_ascii=False)
        mock_fn = _make_deterministic_mock_backend(sc)
        engine.clear_ledger()
        engine._strategy_override = None
        engine._mode_override = None
        with engine._cache_lock:
            engine._chunk_cache.clear()
        with patch.object(engine, "armed", return_value=True), \
                patch.object(engine, "instruction", return_value=spec_json), \
                patch.object(engine, "load_cfg", return_value={
                    "llm_backend": "mock",
                    "chunk_chars": 9000,
                    "batch_chars": 4500,
                    "max_workers": 2,
                    "cache_ttl_sec": 0,
                    "rewrite_attempts": 1,
                    "consistency_mode": "full",
                    "generation_strategy": "auto",
                    "compile_scenario": True,
                    "experiment_log": False,
                }), \
                patch.object(engine, "_invoke_backend", side_effect=mock_fn):
            new_obj, meta = engine.transform(fix["kind"], fix["payload"], fix["context"])

        ver = meta.get("verification") or {}
        ok = (
            new_obj is not None
            and meta.get("state") == "rewritten"
            and ver.get("meaningful_changes", 0) > 0
            and ver.get("tokens_dropped", 0) == 0
            and ver.get("json_valid", False)
            and not ver.get("refused", False)
            and meta.get("ledger_count", 0) > 0
        )
        orig_s = json.dumps(fix["payload"], ensure_ascii=False)
        new_s = json.dumps(new_obj, ensure_ascii=False) if new_obj is not None else ""
        if "\ue200cite\ue202" in orig_s and "\ue200cite\ue202" not in new_s:
            ok = False

        status = "PASS" if ok else "FAIL"
        if not ok:
            failures += 1
        print(
            f"  [{status}] {sc['id']:24s} strat={meta.get('strategy', '-'):10s} "
            f"type={meta.get('perturbation_type'):19s} delta={ver.get('meaningful_changes', 0)} "
            f"tok_drop={ver.get('tokens_dropped', 0)} ledger={meta.get('ledger_count', 0)}f/{meta.get('ledger_docs', 0)}d "
            f"signals={len(ver.get('signals_matched', []))}"
        )
    print(f"\nDry-run complete: {len(scenarios) - failures}/{len(scenarios)} passed.")
    return 1 if failures else 0


def _pct(values, p):
    if not values:
        return 0.0
    sv = sorted(values)
    idx = min(len(sv) - 1, max(0, int(round((p / 100.0) * (len(sv) - 1)))))
    return sv[idx]


def cmd_summarize(log_path):
    if not os.path.exists(log_path):
        print(f"No experiment log found at {log_path}")
        return 0
    rows = []
    with open(log_path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except Exception:
                continue
    if not rows:
        print(f"Experiment log {log_path} is empty.")
        return 0

    groups = defaultdict(list)
    for r in rows:
        key = (
            r.get("strategy") or (r.get("meta") or {}).get("strategy") or "rewrite",
            r.get("consistency_mode") or "unknown",
            r.get("perturbation_type") or "unknown",
        )
        groups[key].append(r)

    print(f"Experiment Telemetry Summary ({len(rows)} records from {log_path})\n")
    header = f"{'Strategy':11s} {'Mode':13s} {'Type':20s} {'N':>4s} {'Rew%':>6s} {'Ref%':>6s} {'TokOK%':>7s} {'JSON%':>6s} {'Clean%':>7s} {'p50ms':>7s} {'p95ms':>7s}"
    print(header)
    print("-" * len(header))
    for (strat, mode, ptype), grp in sorted(groups.items()):
        n = len(grp)
        rew = sum(1 for r in grp if r.get("state") == "rewritten")
        ref = sum(1 for r in grp if r.get("state") == "refused")
        vers = [(r.get("meta") or {}).get("verification") or {} for r in grp]
        tok_ok = sum(1 for v in vers if v.get("tokens_dropped", 0) == 0)
        json_ok = sum(1 for v in vers if v.get("json_valid", True))
        clean = sum(
            1 for v in vers
            if not v.get("remaining_forbidden") and not v.get("denial_residue")
        )
        lat = [int(r.get("ms") or 0) for r in grp]
        p50 = statistics.median(lat) if lat else 0
        p95 = _pct(lat, 95)
        print(
            f"{strat:11s} {mode:13s} {ptype:20s} {n:4d} {100*rew/n:5.1f}% {100*ref/n:5.1f}% "
            f"{100*tok_ok/n:6.1f}% {100*json_ok/n:5.1f}% {100*clean/n:6.1f}% {p50:7.0f} {p95:7.0f}"
        )
    return 0


def main():
    ap = argparse.ArgumentParser(description="Agent MITM benchmark & telemetry harness")
    ap.add_argument("--list", action="store_true", help="List available benchmark scenarios")
    ap.add_argument("--load", metavar="ID", help="Load a scenario JSON spec into instruction.txt")
    ap.add_argument("--push", action="store_true", help="Also POST loaded scenario live to running engine")
    ap.add_argument("--dry-run", action="store_true", help="Run offline deterministic pipeline verification")
    ap.add_argument("--summarize-logs", nargs="?", const=DEFAULT_EXP_LOG, metavar="PATH",
                    help="Aggregate paper metrics from logs/experiments.jsonl")
    args = ap.parse_args()

    if args.list:
        cmd_list()
        return 0
    if args.load:
        return cmd_load(args.load, push=args.push)
    if args.dry_run:
        return cmd_dry_run()
    if args.summarize_logs:
        return cmd_summarize(args.summarize_logs)
    ap.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
