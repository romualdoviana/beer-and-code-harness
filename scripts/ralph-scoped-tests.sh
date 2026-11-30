#!/usr/bin/env bash
# Gate 2 escopado do ralph para repos Laravel + Sail: roda só os testes ligados
# ao que mudou desde o último commit (o ralph commita por fase, então HEAD = início
# da fase). A suíte inteira fica para o fim do run.
#
# Seleção:
#   - tests/**/*Test.php alterado/novo        → ele mesmo
#   - .php alterado em app/, database/, routes/, tests/ (Concerns, Support...)
#                                             → testes que citam o nome da classe (palavra inteira)
#   - tests/Fixtures/**/golden/<chave>/*      → testes que citam <chave>
#   - outro tests/Fixtures/** alterado        → testes que citam o nome do arquivo
#   - config/ e demais arquivos               → nada (os consumidores entram pelos testes deles)
#
# Uso:  ralph.sh --test-cmd "bash ~/.claude/scripts/ralph-scoped-tests.sh" <PHASES.md>
#       ralph-scoped-tests.sh --dry-run    # só lista os testes escolhidos
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

dry_run=false
[ "${1:-}" = "--dry-run" ] && dry_run=true

declare -A selected=()

select_file() {
  [ -f "$1" ] && selected["$1"]=1
  return 0
}

# Fixture: só entre os testes que citam a área da fixture (tests/Fixtures/<área>/...),
# para "interactions" não casar com todo teste que usa a tabela.
select_fixture_tests() {
  local fixture_path=$1 needle=$2 area match
  area=$(printf '%s' "$fixture_path" | cut -d/ -f3)
  while IFS= read -r match; do
    if grep -qwF -- "$needle" "$match"; then
      select_file "$match"
    fi
  done < <(grep -rlF --include='*Test.php' -- "$area" tests || true)
}

select_tests_mentioning() {
  local needle=$1 word_flag=${2:-} match
  [ -n "$needle" ] || return 0
  while IFS= read -r match; do
    select_file "$match"
  done < <(grep -rlF ${word_flag:+"$word_flag"} --include='*Test.php' -- "$needle" tests || true)
}

while IFS= read -r path; do
  case "$path" in
    tests/*Test.php)
      select_file "$path"
      ;;
    tests/Fixtures/*/golden/*/*)
      select_fixture_tests "$path" "$(basename "$(dirname "$path")")"
      ;;
    tests/Fixtures/*)
      file_name=$(basename "$path")
      select_fixture_tests "$path" "${file_name%.*}"
      ;;
    app/*.php|database/*.php|routes/*.php|tests/*.php)
      select_tests_mentioning "$(basename "$path" .php)" -w
      ;;
  esac
done < <({ git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u)

if [ "${#selected[@]}" -eq 0 ]; then
  echo "ralph-scoped-tests: nenhum teste ligado às mudanças desta fase — nada a rodar."
  exit 0
fi

mapfile -t test_files < <(printf '%s\n' "${!selected[@]}" | sort)
echo "ralph-scoped-tests: ${#test_files[@]} arquivo(s) de teste ligados às mudanças:"
printf '  %s\n' "${test_files[@]}"

$dry_run && exit 0

exec vendor/bin/sail artisan test --compact "${test_files[@]}"
