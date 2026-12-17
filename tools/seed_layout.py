#!/usr/bin/env python3
"""Seed library layout lint: every code defined once, identities in their canonical file.

Identity records (places, venues, sports, leagues, teams, seasons, campaigns,
players, figures, positions, businesses, practices, protocols, topics) are shared by many batches, so each has exactly
one canonical file under yaml/catalog/, computed from its code. Batches hold
observations (rosters, numbers, games, results, titles) and reference
identities without defining them. See CONTRIBUTING.md, "Library layout".

Prints the findings and exits 0; --strict exits 1 when there are any.
validate_seeds.py runs it strictly on the whole library.
"""

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re
import sys

from validate_seeds import ROOT, load_document

LAYOUT = json.loads((ROOT / "schemas" / "catalog_layout.json").read_text(encoding="utf-8"))
LIBRARY = ROOT / "yaml"
CATALOG = LAYOUT["catalog_dir"]
CATALOG_EXTENSION = LAYOUT["extension"]
IDENTITY_RULES = LAYOUT["identity_types"]
REGISTRY = "entity_sequences.yaml"


class UnplacedCode(ValueError):
    """An identity code whose shape has no canonical file rule yet."""


def initial(name):
    letter = name[:1]
    return letter if letter.isalpha() else "0"


def _rule_matches(rule, parts):
    if "exact_parts" in rule and len(parts) != rule["exact_parts"]:
        return False
    if "min_parts" in rule and len(parts) < rule["min_parts"]:
        return False
    for index_str, expected in rule.get("equals", {}).items():
        if parts[int(index_str)] != expected:
            return False
    for index_str, prefix in rule.get("starts_with", {}).items():
        if not parts[int(index_str)].startswith(prefix):
            return False
    return True


def _format_rule_path(template, parts):
    def replace(match):
        kind, index_str, arg = match.group(1), match.group(2), match.group(3)
        part = parts[int(index_str)]
        if kind == "part":
            return part
        if kind == "initial":
            return initial(part)
        if kind == "strip":
            return part.removeprefix(arg)
        raise ValueError(f"Unknown layout placeholder: {match.group(0)}")

    return re.sub(r"\{(part|initial|strip):(-?\d+)(?::([^}]+))?\}", replace, template)


def canonical_path(record_type, code):
    """The catalog file that owns an identity record, or None for an observation."""
    rules = IDENTITY_RULES.get(record_type)
    if rules is None:
        return None
    parts = code.split("-")
    for rule in rules:
        if _rule_matches(rule, parts):
            relative = _format_rule_path(rule["path"], parts)
            return f"{CATALOG}/{relative}{CATALOG_EXTENSION}"
    raise UnplacedCode(code)


def walk(node):
    yield from node.get("records", [])
    for group in node.get("groups", []):
        yield from walk(group)


def manifest_files(root):
    return sorted(path for path in root.rglob("*")
                  if path.suffix.lower() in {".json", ".yaml", ".yml"} and path.name != REGISTRY)


def lint(root=LIBRARY):
    definitions = defaultdict(set)  # code (or alias) -> files that define it
    types = {}
    misplaced = []
    unplaced = []
    catalog_observations = []
    for path in manifest_files(root):
        relative = path.relative_to(root).as_posix()
        for record in walk(load_document(path)):
            record_type, code = record["type"], record["code"]
            for name in [code, *record.get("aliases", [])]:
                definitions[name].add(relative)
                types.setdefault(name, record_type)
            try:
                expected = canonical_path(record_type, code)
            except UnplacedCode:
                unplaced.append((relative, record_type, code))
                continue
            if expected is None:
                if relative.startswith(f"{CATALOG}/"):
                    catalog_observations.append((relative, record_type, code))
            elif relative != expected:
                misplaced.append((relative, record_type, code, expected))
    duplicates = {code: sorted(files) for code, files in definitions.items() if len(files) > 1}
    return {"duplicates": duplicates, "types": types, "misplaced": misplaced,
            "unplaced": unplaced, "catalog_observations": catalog_observations}


def issue_count(report):
    return sum(len(report[key]) for key in ("duplicates", "misplaced", "unplaced", "catalog_observations"))


def summary(report):
    return (f"Layout: {len(report['duplicates'])} code(s) defined in more than one file, "
            f"{len(report['misplaced'])} identity record(s) outside their catalog file, "
            f"{len(report['unplaced'])} identity code(s) with no catalog rule, "
            f"{len(report['catalog_observations'])} observation(s) inside the catalog.")


def print_report(report, limit, out=None):
    out = out or sys.stdout
    print(summary(report), file=out)
    if report["duplicates"]:
        print("\nCodes defined in more than one file, by type:", file=out)
        for record_type, count in Counter(report["types"][code] for code in report["duplicates"]).most_common():
            print(f"  {count:6}  {record_type}", file=out)
        print("  File sets:", file=out)
        for files, count in Counter(" + ".join(files) for files in report["duplicates"].values()).most_common(limit):
            print(f"  {count:6}  {files}", file=out)
    if report["misplaced"]:
        print("\nIdentity records outside their catalog file, by current file:", file=out)
        for (current, record_type), count in Counter((row[0], row[1]) for row in report["misplaced"]).most_common(limit):
            print(f"  {count:6}  {record_type:<14} {current}", file=out)
    for key, title in (("unplaced", "Identity codes with no catalog rule"), ("catalog_observations", "Observations inside the catalog")):
        if report[key]:
            print(f"\n{title}:", file=out)
            for current, record_type, code in report[key][:limit]:
                print(f"  {record_type:<14} {code}  ({current})", file=out)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("root", nargs="?", type=Path, default=LIBRARY, help="library root (default: yaml/)")
    parser.add_argument("--strict", action="store_true", help="exit 1 when there are findings")
    parser.add_argument("--limit", type=int, default=15, help="rows to print per section")
    args = parser.parse_args(argv)
    report = lint(args.root)
    print_report(report, args.limit)
    return 1 if args.strict and issue_count(report) else 0


if __name__ == "__main__":
    sys.exit(main())
