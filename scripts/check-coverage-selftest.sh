#!/usr/bin/env bash
# Autoteste de scripts/check-coverage.sh (tarefa C-00B).
#
# Monta um workspace sintético (só pastas e Cargo.toml vazios) num diretório
# temporário e alimenta o check-coverage com resumos JSON sintéticos no
# formato do `cargo llvm-cov report --json --summary-only`. Confirma: caso que
# passa (incl. fronteira de 90% e crate "n/a"), falha por crate (exit 1 e
# crate apontado), falha fechada para arquivo fora de crate conhecido e
# entrada inválida (exit 2). Não roda cargo nem altera o repositório.

# Mesma checagem de versão do check-coverage.sh (ver comentário lá).
lm_need_major=4
lm_need_minor=3
case "${LOCKMESH_BASH_MIN_MAJOR-}" in
    '') ;;
    *[!0-9]* | ????*)
        echo "erro: LOCKMESH_BASH_MIN_MAJOR inválida: '${LOCKMESH_BASH_MIN_MAJOR}'" >&2
        exit 2 ;;
    *)
        if [ "$LOCKMESH_BASH_MIN_MAJOR" -gt "$lm_need_major" ]; then
            lm_need_major=$LOCKMESH_BASH_MIN_MAJOR
            lm_need_minor=0
        fi ;;
esac
if [ -z "${BASH_VERSION-}" ] || [ "${BASH_VERSINFO[0]}" -lt "$lm_need_major" ] ||
    { [ "${BASH_VERSINFO[0]}" -eq "$lm_need_major" ] && [ "${BASH_VERSINFO[1]}" -lt "$lm_need_minor" ]; }; then
    echo "erro: requer bash >= $lm_need_major.$lm_need_minor (atual: ${BASH_VERSION:-não é bash})" >&2
    exit 2
fi
unset CDPATH

set -euo pipefail

# Hermético: a variável de exclusões vem só de cada caso.
unset COVERAGE_IGNORE_REGEX LOCKMESH_BASH_MIN_MAJOR

SELF="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
CHECK="$ROOT/scripts/check-coverage.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/check-coverage-selftest.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

failures=0

# expect <descrição> <exit esperado> <padrão esperado na saída ou ""> [VAR=valor ...] -- <comando e args>
expect() {
    local desc="$1" want_rc="$2" want_pat="$3"
    shift 3
    local envs=()
    while [[ $# -gt 0 && "$1" != "--" ]]; do envs+=("$1"); shift; done
    [[ $# -gt 0 ]] || { echo "selftest: expect sem '--' em '$desc'" >&2; exit 2; }
    shift
    local out rc=0
    out="$(env ${envs[@]+"${envs[@]}"} "$@" 2>&1)" || rc=$?
    if [[ "$rc" -ne "$want_rc" ]]; then
        echo "FALHOU: $desc: exit $rc, esperado $want_rc" >&2
        printf '%s\n' "$out" | sed 's/^/    /' >&2
        failures=$((failures + 1))
        return
    fi
    if [[ -n "$want_pat" ]] && ! grep -qF -- "$want_pat" <<<"$out"; then
        echo "FALHOU: $desc: saída não contém '$want_pat'" >&2
        printf '%s\n' "$out" | sed 's/^/    /' >&2
        failures=$((failures + 1))
        return
    fi
    echo "ok: $desc"
}

# Workspace sintético: crates a, b, vazio (n/a) e design/gen.
WS="$WORK/ws"
for d in crates/a crates/b crates/vazio design/gen; do
    mkdir -p "$WS/$d/src"
    : >"$WS/$d/Cargo.toml"
done

# report <arquivo> <linhas "caminho count covered">...: escreve um resumo
# sintético. Caminhos relativos são prefixados com $WS; absolutos ficam como estão.
report() {
    local out="$1" first=1 path count covered
    shift
    {
        printf '{"type":"llvm.coverage.json.export","version":"3.1.0","data":[{"files":['
        for row in "$@"; do
            read -r path count covered <<<"$row"
            [[ "$path" == /* ]] || path="$WS/$path"
            [[ $first -eq 1 ]] || printf ','
            first=0
            printf '{"filename":"%s","summary":{"lines":{"count":%s,"covered":%s,"percent":0}}}' "$path" "$count" "$covered"
        done
        printf '],"totals":{"lines":{"count":0,"covered":0,"percent":0}}}]}\n'
    } >"$out"
}

J="$WORK/r.json"

# 1. Passa: a 95%, b exatamente 90% (fronteira), design/gen 100%, vazio n/a.
report "$J" "crates/a/src/lib.rs 100 95" "crates/b/src/lib.rs 50 45" "crates/b/src/x.rs 50 45" \
    "design/gen/src/lib.rs 10 10"
expect "tudo >= 90% passa" 0 "check-coverage: ok (4 crates" -- "$CHECK" --root "$WS" --json "$J"
expect "crate sem arquivos aparece como n/a" 0 "crates/vazio" -- "$CHECK" --root "$WS" --json "$J"
expect "fronteira de 90% exatos passa" 0 "90.00%  ok" -- "$CHECK" --root "$WS" --json "$J"

# 2. n/a: crate só com arquivos de 0 linhas não falha.
report "$J" "crates/a/src/lib.rs 10 10" "crates/vazio/src/lib.rs 0 0"
expect "crate com 0 linhas é n/a" 0 "n/a (sem linhas instrumentáveis)" -- "$CHECK" --root "$WS" --json "$J"

# 3. Falha por crate, mesmo com total >= 90%: b 89.99%.
report "$J" "crates/a/src/lib.rs 100000 100000" "crates/b/src/lib.rs 10000 8999"
expect "crate b < 90% falha (total ok)" 1 "crate 'crates/b' com cobertura de linhas 89.99% (8999/10000)" \
    -- "$CHECK" --root "$WS" --json "$J"

# 3b. Falha em design/gen.
report "$J" "crates/a/src/lib.rs 10 10" "design/gen/src/lib.rs 10 8"
expect "design/gen < 90% falha" 1 "crate 'design/gen'" -- "$CHECK" --root "$WS" --json "$J"

# 4. Falha fechada: arquivo fora de crate conhecido / fora do workspace.
report "$J" "crates/a/src/lib.rs 10 10" "fuzz/src/lib.rs 1 1"
expect "arquivo fora de crate conhecido" 1 "arquivo fora de crate conhecido" -- "$CHECK" --root "$WS" --json "$J"
report "$J" "crates/a/src/lib.rs 10 10" "crates/sem-manifest/src/lib.rs 1 1"
expect "crate sem Cargo.toml" 1 "crates/sem-manifest/src/lib.rs" -- "$CHECK" --root "$WS" --json "$J"
report "$J" "crates/a/src/lib.rs 10 10" "$WORK/ws-irmao/crates/a/src/lib.rs 1 1"
expect "arquivo fora do workspace (prefixo irmão)" 1 "arquivo fora do workspace" -- "$CHECK" --root "$WS" --json "$J"
report "$J" "crates/a/src/lib.rs 10 10" "crates/../fuzz/x.rs 1 1"
expect "caminho com .. => exit 2" 2 "caminho não normalizado" -- "$CHECK" --root "$WS" --json "$J"

# 5. Entrada inválida => exit 2.
printf '{' >"$J"
expect "JSON malformado => exit 2" 2 "resumo JSON do cargo-llvm-cov inválido" -- "$CHECK" --root "$WS" --json "$J"
printf '{"type":"outro","data":[]}' >"$J"
expect "type inesperado => exit 2" 2 "type inesperado" -- "$CHECK" --root "$WS" --json "$J"
printf '{"type":"llvm.coverage.json.export","data":[{"files":[]}]}' >"$J"
expect "files vazio => exit 2" 2 "files ausente ou vazio" -- "$CHECK" --root "$WS" --json "$J"
printf '{"type":"llvm.coverage.json.export","data":[{"files":[]},{"files":[]}]}' >"$J"
expect "data com 2 elementos => exit 2" 2 "exatamente 1 elemento" -- "$CHECK" --root "$WS" --json "$J"
report "$J" "crates/a/src/lib.rs 10 11"
expect "covered > count => exit 2" 2 "summary.lines inválido" -- "$CHECK" --root "$WS" --json "$J"
report "$J" "crates/a/src/lib.rs 10.5 10"
expect "count fracionário => exit 2" 2 "summary.lines inválido" -- "$CHECK" --root "$WS" --json "$J"
report "$J" "crates/a/src/lib.rs -1 0"
expect "count negativo => exit 2" 2 "summary.lines inválido" -- "$CHECK" --root "$WS" --json "$J"
report "$J" "crates/a/src/lib.rs \"10\" 10"
expect "count como string => exit 2" 2 "summary.lines inválido" -- "$CHECK" --root "$WS" --json "$J"
report "$J" "crates/a/src/lib.rs 1e300 0"
expect "count gigante => exit 2" 2 "summary.lines inválido" -- "$CHECK" --root "$WS" --json "$J"
printf '{"type":"llvm.coverage.json.export","data":[{"files":[{"filename":"%s/crates/a/src/lib.rs"}]}]}' "$WS" >"$J"
expect "sem summary.lines => exit 2" 2 "summary.lines inválido" -- "$CHECK" --root "$WS" --json "$J"
printf '{"type":"llvm.coverage.json.export","data":[{"files":[{"filename":1,"summary":{"lines":{"count":1,"covered":1}}}]}]}' >"$J"
expect "filename não string => exit 2" 2 "filename inválido" -- "$CHECK" --root "$WS" --json "$J"

# 6. Uso e configuração => exit 2.
report "$J" "crates/a/src/lib.rs 10 10"
expect "JSON inexistente => exit 2" 2 "arquivo JSON inexistente" -- "$CHECK" --root "$WS" --json "$WORK/nao-existe.json"
expect "raiz inexistente => exit 2" 2 "raiz inexistente" -- "$CHECK" --root "$WORK/nao-existe" --json "$J"
mkdir -p "$WORK/sem-crates"
expect "raiz sem crates => exit 2" 2 "nenhum crate encontrado" -- "$CHECK" --root "$WORK/sem-crates" --json "$J"
expect "argumento desconhecido => exit 2" 2 "argumento desconhecido" -- "$CHECK" --xyz
expect "COVERAGE_IGNORE_REGEX divergente => exit 2" 2 "difere das exclusões" \
    COVERAGE_IGNORE_REGEX='src/main\.rs$' -- "$CHECK" --root "$WS" --json "$J"
expect "COVERAGE_IGNORE_REGEX igual passa" 0 "check-coverage: ok" \
    COVERAGE_IGNORE_REGEX='(crates/vault-tokens/src/generated\.rs|/crates/vault-cli/src/main\.rs|/design/gen/src/main\.rs)$' -- "$CHECK" --root "$WS" --json "$J"

# 7. Versão do bash: o mínimo só pode subir (BASH_VERSINFO é readonly e não
#    dá para simular bash antigo); e fora do bash (sh/dash) falha com exit 2.
expect "bash abaixo do mínimo => exit 2" 2 "requer bash >= 99.0" \
    LOCKMESH_BASH_MIN_MAJOR=99 -- "$CHECK" --root "$WS" --json "$J"
expect "LOCKMESH_BASH_MIN_MAJOR menor não baixa o mínimo" 0 "check-coverage: ok" \
    LOCKMESH_BASH_MIN_MAJOR=1 -- "$CHECK" --root "$WS" --json "$J"
expect "LOCKMESH_BASH_MIN_MAJOR inválida => exit 2" 2 "LOCKMESH_BASH_MIN_MAJOR inválida" \
    LOCKMESH_BASH_MIN_MAJOR=x -- "$CHECK" --root "$WS" --json "$J"
expect "autoteste também exige bash >= 4.3" 2 "requer bash >= 99.0" \
    LOCKMESH_BASH_MIN_MAJOR=99 -- bash "$SELF"
if command -v sh >/dev/null 2>&1 && [[ -z "$(sh -c 'printf %s "${BASH_VERSION-}"')" ]]; then
    expect "rodar com sh (não bash) => exit 2" 2 "requer bash" -- sh "$CHECK" --root "$WS" --json "$J"
else
    echo "pulado: 'sh' ausente ou é bash"
fi

# 7b. Chave de array vinda de caminho não confiável não é avaliada: um `$(...)`
#     no nome do crate (no relatório ou numa pasta do disco) não executa.
#     No bash >= 5.2 a reavaliação já não acontece por padrão; BASH_COMPAT=51
#     restaura o comportamento das versões 4.3..5.1 (aceitas pelo script), para
#     que o caso detecte a regressão também num runner com bash novo.
cd "$WORK"
printf '{"type":"llvm.coverage.json.export","data":[{"files":[{"filename":"%s/crates/$(touch pwned)/src/lib.rs","summary":{"lines":{"count":1,"covered":1}}}]}]}' "$WS" >"$J"
expect "\$(...) no caminho do relatório não executa" 1 "arquivo fora de crate conhecido" BASH_COMPAT=51 -- "$CHECK" --root "$WS" --json "$J"
WS2="$WORK/ws-injecao"
mkdir -p "$WS2/crates/\$(touch pwned2)/src"
: >"$WS2/crates/\$(touch pwned2)/Cargo.toml"
printf '{"type":"llvm.coverage.json.export","data":[{"files":[{"filename":"%s/crates/$(touch pwned2)/src/lib.rs","summary":{"lines":{"count":10,"covered":5}}}]}]}' "$WS2" >"$J"
expect "\$(...) no nome da pasta do crate não executa" 1 "com cobertura de linhas 50.00%" BASH_COMPAT=51 -- "$CHECK" --root "$WS2" --json "$J"
for m in pwned pwned2; do
    if [[ -e "$WORK/$m" ]]; then
        echo "FALHOU: chave de array executou comando (marcador $m criado)" >&2
        failures=$((failures + 1))
    else
        echo "ok: marcador $m não foi criado"
    fi
done
cd "$ROOT"
report "$J" "crates/a/src/lib.rs 10 10"

# 7c. Guarda de "main.rs trivial" sobre os main.rs excluídos da cobertura.
WM="$WORK/ws-main"
mkdir -p "$WM/crates/vault-cli/src" "$WM/design/gen/src"
: >"$WM/crates/vault-cli/Cargo.toml"
: >"$WM/design/gen/Cargo.toml"
JM="$WORK/main.json"
printf '{"type":"llvm.coverage.json.export","data":[{"files":[{"filename":"%s/crates/vault-cli/src/lib.rs","summary":{"lines":{"count":10,"covered":10}}}]}]}' "$WM" >"$JM"
MAIN_OK='//! Binário: só delega.
/// Ponto de entrada.
fn main() -> std::process::ExitCode {
    // delega
    std::process::ExitCode::from(vault_cli::run(std::env::args()))
}'
# main_rs <conteúdo do vault-cli> [conteúdo do design/gen]
main_rs() {
    printf '%s\n' "$1" >"$WM/crates/vault-cli/src/main.rs"
    printf '%s\n' "${2:-$MAIN_OK}" >"$WM/design/gen/src/main.rs"
}
main_rs "$MAIN_OK"
expect "main.rs trivial passa" 0 "check-coverage: ok" -- "$CHECK" --root "$WM" --json "$JM"
rm -f "$WM/crates/vault-cli/src/main.rs" "$WM/design/gen/src/main.rs"
expect "main.rs ausente não é checado" 0 "check-coverage: ok" -- "$CHECK" --root "$WM" --json "$JM"
main_rs "$MAIN_OK"$'\nfn helper() {}'
expect "main.rs com fn extra falha" 1 "exatamente uma fn (a fn main); tem 2 fn: crates/vault-cli/src/main.rs" \
    -- "$CHECK" --root "$WM" --json "$JM"
main_rs '//! sem main' "$MAIN_OK"
expect "main.rs sem fn main falha" 1 "tem 0 fn: crates/vault-cli/src/main.rs" -- "$CHECK" --root "$WM" --json "$JM"
main_rs "$MAIN_OK" "$MAIN_OK"$'\nmod logica;'
expect "main.rs com mod falha (design/gen)" 1 "item não trivial" -- "$CHECK" --root "$WM" --json "$JM"
main_rs "$MAIN_OK"$'\nimpl X {}'
expect "main.rs com impl falha" 1 "item não trivial" -- "$CHECK" --root "$WM" --json "$JM"
main_rs "$MAIN_OK"$'\ninclude!("x.rs");'
expect "main.rs com include! falha" 1 "item não trivial" -- "$CHECK" --root "$WM" --json "$JM"
main_rs "$MAIN_OK"$'\n/* fn escondida() {} */'
expect "main.rs com comentário de bloco falha" 1 "comentário de bloco" -- "$CHECK" --root "$WM" --json "$JM"
long="fn main() {"
for _ in $(seq 1 15); do long+=$'\n    let _ = 1;'; done
long+=$'\n}'
main_rs "$long"
expect "main.rs longo falha" 1 "tem 17 linhas de código (máximo 15)" -- "$CHECK" --root "$WM" --json "$JM"
main_rs "$MAIN_OK"
printf '%s\n' "$MAIN_OK" >"$WORK/main-fora.rs"
rm -f "$WM/crates/vault-cli/src/main.rs"
ln -s "$WORK/main-fora.rs" "$WM/crates/vault-cli/src/main.rs"
expect "main.rs symlink falha" 1 "é symlink" -- "$CHECK" --root "$WM" --json "$JM"
rm -f "$WM/crates/vault-cli/src/main.rs"
# Outro crate com src/main.rs NÃO é excluído pelo regex: ele precisa constar
# do relatório e contar para a cobertura (o regex exige o caminho completo).
if [[ "$WS/crates/a/src/main.rs" =~ (crates/vault-tokens/src/generated\.rs|/crates/vault-cli/src/main\.rs|/design/gen/src/main\.rs)$ ]]; then
    echo "FALHOU: regex de exclusão casa com src/main.rs de outro crate" >&2
    failures=$((failures + 1))
else
    echo "ok: regex de exclusão não casa com src/main.rs de outro crate"
fi

# 8. CDPATH: --root relativo com um diretório-isca de mesmo nome no CDPATH.
#    Sem `unset CDPATH`, o `cd` iria para a isca (sem crates => exit 2).
mkdir -p "$WORK/isca/ws"
cd "$WORK"
expect "CDPATH não desvia --root relativo" 0 "check-coverage: ok (4 crates" \
    CDPATH="$WORK/isca" -- "$CHECK" --root ws --json "$J"
cd "$ROOT"

if [[ "$failures" -gt 0 ]]; then
    echo "check-coverage-selftest: $failures caso(s) falharam" >&2
    exit 1
fi
echo "check-coverage-selftest: todos os casos passaram"
