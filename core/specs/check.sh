#!/bin/sh
# Runs the model checker on every spec here. Each spec must pass and each mutant must fail.
# Needs Java and tla2tools.jar from https://github.com/tlaplus/tlaplus/releases.
set -eu
cd "$(dirname "$0")"

jar="${TLA_JAR:-$HOME/.cache/tla/jar/tla2tools.jar}"
java="${TLA_JAVA:-$HOME/.cache/tla/jre/Contents/Home/bin/java}"
[ -x "$java" ] || java=java
if [ ! -f "$jar" ]; then
  echo "No tla2tools.jar at $jar. Download it from the tlaplus releases page, or set TLA_JAR." >&2
  exit 2
fi

# TLC exits 0 when every check holds, 12 when an invariant fails, 13 when a liveness property fails.
check() {
  work="$(mktemp -d)"
  code=0
  "$java" -XX:+UseParallelGC -cp "$jar" tlc2.TLC -metadir "$work" -config "$2" "$1.tla" >"$work/out.txt" 2>&1 || code=$?
  result="$(grep -E "is violated|No error has been found" "$work/out.txt" | head -n 1 || true)"
  echo "$2: exit $code. ${result:-See $work/out.txt}"
  return "$code"
}

for spec in *.tla; do
  name="${spec%.tla}"
  check "$name" "$name.cfg" || { echo "$name must pass." >&2; exit 1; }
  for mutant in mutants/"$name".*.cfg; do
    [ -f "$mutant" ] || { echo "$name has no mutant, so its pass proves nothing." >&2; exit 1; }
    code=0
    check "$name" "$mutant" || code=$?
    if [ "$code" -ne 12 ] && [ "$code" -ne 13 ]; then
      echo "$mutant must fail a check." >&2
      exit 1
    fi
  done
done
echo "Specs: every spec passed, and every mutant failed."
