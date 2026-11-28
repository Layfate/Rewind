#!/usr/bin/env bash
# Type checks the library, tests and examples with luau-lsp, Luau's new type
# solver and Roblox's type definitions. Then checks that each file in
# tests/types/fail produces the error its `-- expect-error:` line names: a
# type that silently became `unknown` would make those files pass, so this
# catches it.
#
# Usage: scripts/check-types.sh path/to/globalTypes.d.luau
#   (from https://github.com/JohnnyMorganz/luau-lsp/blob/main/scripts/globalTypes.d.luau)
# Set LUAU_LSP to use a luau-lsp that isn't on PATH.
set -uo pipefail
cd "$(dirname "$0")/.."

LSP="${LUAU_LSP:-luau-lsp}"
DEFS="${1:?usage: scripts/check-types.sh path/to/globalTypes.d.luau}"
status=0

rojo sourcemap dev.project.json --output sourcemap.json >/dev/null || exit 1

analyze() {
	"$LSP" analyze \
		--platform=roblox \
		--sourcemap=sourcemap.json \
		--definitions=@roblox="$DEFS" \
		--flag:LuauSolverV2=true \
		--base-luaurc=.luaurc \
		"$@" 2>&1 | grep -v -e '^\[WARN\]' -e '^\[INFO\]'
	return "${PIPESTATUS[0]}"
}

echo "== library, tests and examples"
analyze --ignore="tests/types/fail/**" src tests examples || status=1

echo "== type tests that must fail"
for file in tests/types/fail/*.luau; do
	expected=$(sed -n 's/^-- expect-error: //p' "$file" | head -n 1)
	if [ -z "$expected" ]; then
		echo "FAIL $file has no '-- expect-error:' line"
		status=1
		continue
	fi
	output=$(analyze "$file")
	if grep -qF -- "$expected" <<<"$output"; then
		echo "ok   $file"
	else
		echo "FAIL $file: expected an error containing: $expected"
		echo "$output"
		status=1
	fi
done

exit $status
