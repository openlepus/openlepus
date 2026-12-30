#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
git init -q -b main "$tmp/history"
cd "$tmp/history"
git config user.email release@example.invalid
git config user.name "Release test"
commit() { git commit -q --allow-empty -m "$1"; }
commit "feat: first boot"
commit "docs: setup guide"
commit "feat: first router change"
git tag v0.0.1-rc.1
commit "fix: second candidate change"
git tag v0.0.1-rc.2
bash "$here/plan.sh" HEAD "$tmp/first"
jq -e '.base==null and .stable=="v0.0.1" and .rc=="v0.0.1-rc.3"' "$tmp/first/plan.json"
grep -q 'first router change' "$tmp/first/CHANGELOG.md"
grep -q 'second candidate change' "$tmp/first/CHANGELOG.md"
grep -q 'first boot' "$tmp/first/CHANGELOG.md"
grep -q 'setup guide' "$tmp/first/CHANGELOG.md"
grep -Fq '## 0.0.1 ' "$tmp/first/CHANGELOG.md"
grep -Fq 'Features (2)' "$tmp/first/RELEASE_NOTES.md"
grep -Fq 'Documentation (1)' "$tmp/first/RELEASE_NOTES.md"
grep -q 'first boot' "$tmp/first/RELEASE_NOTES.md"
git tag v0.0.1
commit "feat: new service"
git tag v0.1.0-rc.1
bash "$here/plan.sh" HEAD "$tmp/second"
jq -e '.base=="v0.0.1" and .stable=="v0.1.0" and .rc=="v0.1.0-rc.2"' "$tmp/second/plan.json"
grep -q 'new service' "$tmp/second/CHANGELOG.md"
if grep -Eq 'first router change|second candidate change' "$tmp/second/CHANGELOG.md"; then exit 1; fi
git tag v0.1.0
commit "docs: clarify instructions"
bash "$here/plan.sh" HEAD "$tmp/empty"
test ! -e "$tmp/empty/plan.json"
test "$(git tag | wc -l)" -eq 5
