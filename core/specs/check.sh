#!/bin/sh
# Runs the model checker on every spec here. Each config must pass, and each mutant must fail
# the one check its config names. SLOW=1 also runs the configs in slow/.
# Needs Java and tla2tools.jar from https://github.com/tlaplus/tlaplus/releases.
set -eu
CDPATH= cd "$(dirname "$0")"

jar="${TLA_JAR:-$HOME/.cache/tla/jar/tla2tools.jar}"
java="${TLA_JAVA:-$HOME/.cache/tla/jre/Contents/Home/bin/java}"
[ -x "$java" ] || java=java
if [ ! -f "$jar" ]; then
  echo "No tla2tools.jar at $jar. Download it from the tlaplus releases page, or set TLA_JAR." >&2
  exit 2
fi

started="$(date +%s)"

# TLC exits 0 when every check holds, 12 when an invariant fails, and 13 when a property fails.
# A liveness failure does not name the property, so each mutant config names one check.
check() {
  work="$(mktemp -d)"
  code=0
  "$java" -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers auto -metadir "$work" -config "$2" "$1.tla" >"$work/out.txt" 2>&1 || code=$?
  result="$(grep -E "is violated|were violated|No error has been found" "$work/out.txt" | head -n 1 || true)"
  states="$(grep -Eo "[0-9]+ distinct states found" "$work/out.txt" | tail -n 1 || true)"
  echo "$2: exit $code. ${result:-See $work/out.txt} ${states:+($states)}"
  return "$code"
}

for spec in *.tla; do
  name="${spec%.tla}"
  configs="$name.cfg $(ls "$name".*.cfg 2>/dev/null || true)"
  if [ "${SLOW:-}" = 1 ]; then
    configs="$configs $(ls slow/"$name".*.cfg 2>/dev/null || true)"
  fi
  for config in $configs; do
    check "$name" "$config" || { echo "$config must pass." >&2; exit 1; }
  done
  for mutant in mutants/"$name".*.cfg; do
    [ -f "$mutant" ] || { echo "$name has no mutant, so its pass proves nothing." >&2; exit 1; }
    named="$(sed -n -E 's/^(INVARIANT|PROPERTY) ([A-Za-z]+)$/\2/p' "$mutant")"
    if [ "$(echo "$named" | wc -w)" -ne 1 ]; then
      echo "$mutant must name one check with INVARIANT or PROPERTY." >&2
      exit 1
    fi
    code=0
    check "$name" "$mutant" || code=$?
    case "$code:$result" in
      12:*" $named is violated."*|13:*" $named is violated."*|13:*"Temporal properties were violated."*) ;;
      *) echo "$mutant must fail $named." >&2; exit 1 ;;
    esac
  done
done
echo "Specs: every spec passed, and every mutant failed its named check, in $(( $(date +%s) - started )) seconds."
