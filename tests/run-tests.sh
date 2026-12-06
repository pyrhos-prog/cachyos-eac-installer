#!/usr/bin/env bash
# Ejecuta toda la batería:  bash tests/run-tests.sh [patrón]
set -u
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
# shellcheck disable=SC1091
source ./testlib.sh
pattern="${1:-}"
for f in test_*.sh; do
    # shellcheck disable=SC1090
    source "./$f"
done
echo "cachyos-eac-installer · tests"
for fn in $(declare -F | awk '{print $3}' | grep '^test_' | sort); do
    [[ -z "$pattern" || "$fn" == *$pattern* ]] && run_test "$fn"
done
echo; echo "Resultado: $T_PASS correctos, $T_FAIL fallidos"
[[ $T_FAIL -eq 0 ]]
