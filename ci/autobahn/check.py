# Fails when an Autobahn case did not pass. Cases 12 and 13 (compression)
# are not run: the server never agrees to permessage-deflate.
# NON-STRICT and INFORMATIONAL count as a pass, as in Autobahn itself.
# The same check runs in the dox-http-native repo.
import json
import sys

PASS = {"OK", "NON-STRICT", "INFORMATIONAL"}
cases = json.load(open(sys.argv[1]))["dox"]
bad = {
    k: (v["behavior"], v["behaviorClose"])
    for k, v in cases.items()
    if v["behavior"] not in PASS or v["behaviorClose"] not in PASS
}
counts = {}
for v in cases.values():
    counts[v["behavior"]] = counts.get(v["behavior"], 0) + 1
print(f"{len(cases)} cases: {counts}")
if len(cases) < 300:
    sys.exit(f"only {len(cases)} cases ran")
if bad:
    sys.exit(f"failed: {bad}")
