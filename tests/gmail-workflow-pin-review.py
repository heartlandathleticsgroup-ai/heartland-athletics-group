#!/usr/bin/env python3
"""Offline review of explicit action refs in the checked-out draft.
Not proof of GitHub platform-generated workflows or transitive supply-chain safety.
"""
from pathlib import Path
import re
root = Path(".github/workflows")
files = sorted([*root.glob("*.yml"), *root.glob("*.yaml")])
assert files, "No workflow files"
references = []
for file in files:
    for number, line in enumerate(file.read_text().splitlines(), 1):
        match = re.match(r"^\s*(?:-\s*)?uses:\s*(.*?)\s*(?:#.*)?$", line)
        if not match:
            continue
        ref = match.group(1).strip().strip("'\"")
        # Existing workflows use only explicit GitHub repository actions.
        # New reference forms require a deliberate review, not silent skipping.
        assert re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_./-]+)?@[a-f0-9]{40}", ref), f"Unreviewed action reference: {file}:{number}"
        references.append((file.name, ref))
assert references, "Expected existing action dependencies"
assert ("cms-review.yml", "actions/checkout@11d5960a326750d5838078e36cf38b85af677262") in references
assert ("cms-review.yml", "actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020") in references
assert ("twilio-public-evidence.yml", "actions/checkout@11d5960a326750d5838078e36cf38b85af677262") in references
assert not any("welcome-scheduler" in f.name for f in files)
print(f"PASS: {len(files)} repository workflow files, {len(references)} explicit action references pinned; scheduler candidate remains outside active workflows")
