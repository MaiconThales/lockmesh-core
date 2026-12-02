#!/usr/bin/env bash
# Gate de cobertura POR CRATE (RNF-08, plan.md §5.1, tarefa C-00B).
#
# O `cargo llvm-cov --fail-under-lines 90` do CI só olha o total do workspace.
# Este script lê o resumo JSON do cargo-llvm-cov, agrupa os arquivos por crate
# (`crates/<nome>/` e `design/gen/`) e exige >= 90% de LINHAS em cada um.
#
# Regras:
#   - A lista de crates vem do disco (`crates/*/Cargo.toml` e
#     `design/gen/Cargo.toml`), não do JSON: crate sem arquivo no relatório (ex.:
#     só `//!`) ou só com arquivos de 0 linhas instrumentáveis aparece como
#     "n/a" e não falha. Deixa de ser "n/a" assim que ganhar código.
#   - Crate com linhas e cobertura < 90% => violação (exit 1). A conta é inteira
#     (covered * 100 >= 90 * count), sem ponto flutuante.
#   - Falha fechada: arquivo do relatório fora do workspace, ou dentro dele mas
#     fora de um crate conhecido, é violação (exit 1). JSON inválido, formato
#     inesperado, números inválidos ou erro de ferramenta => exit 2.
#   - As exclusões são a lista fechada do plan.md §5.1 (IGNORE_REGEX abaixo). Se
#     COVERAGE_IGNORE_REGEX estiver definida (o CI a define para o comando de
#     cobertura total), ela precisa ser idêntica; divergência => exit 2.
#     Lista (plan.md §5.1):
#       crates/vault-tokens/src/generated.rs  código gerado (só constantes),
#                                             conferido pelo `design/gen --check`;
#       crates/vault-cli/src/main.rs          `main.rs` trivial (ver abaixo);
#       design/gen/src/main.rs                `main.rs` trivial (ver abaixo).
#     Só esses dois `main.rs` são excluídos (caminho completo, não qualquer
#     `src/main.rs`).
#   - Guarda mecânica de "main.rs trivial" (TRIVIAL_MAINS): cada `main.rs`
#     excluído, se existir, precisa ser arquivo regular (não symlink), sem
#     comentário de bloco, com exatamente uma `fn` (a `fn main`), sem `mod`,
#     `impl`, `struct`, `enum`, `trait`, `union`, `macro_rules!` nem `include*!`,
#     e com no máximo MAX_MAIN_CODE_LINES linhas de código (linhas não vazias e
#     que não são só comentário `//`). Violação => exit 1.
#     Em particular, a lógica do `vault-cli` (C-036) vai para `lib.rs`/módulos
#     do crate (que contam para a cobertura); o `main.rs` só lê argumentos,
#     chama a biblioteca e converte o resultado em `ExitCode`.
#
# Uso:
#   check-coverage.sh [--root <dir>] [--json <arquivo>]
#     --root  raiz do workspace (padrão: pasta acima deste script).
#     --json  lê o resumo deste arquivo em vez de rodar
#             `cargo llvm-cov report --json --summary-only` (usado no autoteste;
#             no CI o script roda o report sobre os dados do passo anterior).
#
# Saída: 0 = ok; 1 = cobertura abaixo do mínimo, arquivo fora de crate
# conhecido ou main.rs excluído que não é trivial; 2 = erro de uso, de configuração, de ferramenta ou de entrada.

# --- Versão do bash -----------------------------------------------------------
# Sintaxe compatível com bash 3.2 e com sh (POSIX) para chegar até aqui em
# shells antigos (ex.: /bin/bash 3.2 do macOS) e falhar com mensagem clara.
# LOCKMESH_BASH_MIN_MAJOR (só para o autoteste) pode SUBIR o mínimo, nunca
# baixar.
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
# CDPATH faria `cd <relativo>` ir para outro diretório (e imprimir o caminho).
unset CDPATH

set -euo pipefail

# Exclusões permitidas (plan.md §5.1, lista fechada).
IGNORE_REGEX='(crates/vault-tokens/src/generated\.rs|/crates/vault-cli/src/main\.rs|/design/gen/src/main\.rs)$'
# Cobertura mínima de linhas, em %.
MIN_PCT=90
# `main.rs` excluídos por IGNORE_REGEX, sujeitos à guarda de trivialidade.
TRIVIAL_MAINS=(crates/vault-cli/src/main.rs design/gen/src/main.rs)
# Máximo de linhas de código (sem vazias e sem comentários `//`) num main.rs trivial.
MAX_MAIN_CODE_LINES=15

usage() {
    echo "uso: $0 [--root <dir>] [--json <arquivo>]" >&2
    exit 2
}

root_arg=""
json_file=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --root)
            [[ $# -ge 2 && -n "$2" ]] || usage
            root_arg="$2"; shift 2 ;;
        --json)
            [[ $# -ge 2 && -n "$2" ]] || usage
            json_file="$2"; shift 2 ;;
        -h|--help) usage ;;
        *) echo "argumento desconhecido: $1" >&2; usage ;;
    esac
done

command -v jq >/dev/null 2>&1 || { echo "erro: 'jq' não encontrado no PATH" >&2; exit 2; }

if [[ -n "${COVERAGE_IGNORE_REGEX+x}" && "$COVERAGE_IGNORE_REGEX" != "$IGNORE_REGEX" ]]; then
    echo "erro: COVERAGE_IGNORE_REGEX ('$COVERAGE_IGNORE_REGEX') difere das exclusões do plan.md §5.1 ('$IGNORE_REGEX')" >&2
    exit 2
fi

[[ -n "$root_arg" ]] || root_arg="$(dirname -- "${BASH_SOURCE[0]}")/.."
if [[ ! -d "$root_arg" ]]; then
    echo "erro: raiz inexistente: '$root_arg'" >&2
    exit 2
fi
# Caminho lógico e físico (symlinks resolvidos): o relatório pode usar qualquer um.
if ! root_logical="$(cd -- "$root_arg" && pwd -L)" || ! root="$(cd -- "$root_arg" && pwd -P)"; then
    echo "erro: não foi possível entrar na raiz: '$root_arg'" >&2
    exit 2
fi

# Crates conhecidos (do disco).
declare -A COUNT=() COVERED=()
groups=()
for manifest in "$root"/crates/*/Cargo.toml "$root"/design/gen/Cargo.toml; do
    [[ -f "$manifest" ]] || continue
    dir="${manifest%/Cargo.toml}"
    g="${dir#"$root"/}"
    groups+=("$g")
    COUNT["$g"]=0
    COVERED["$g"]=0
done
if [[ ${#groups[@]} -eq 0 ]]; then
    echo "erro: nenhum crate encontrado em '$root' (crates/*/Cargo.toml, design/gen/Cargo.toml)" >&2
    exit 2
fi

# Resumo JSON.
if [[ -n "$json_file" ]]; then
    if [[ ! -f "$json_file" ]]; then
        echo "erro: arquivo JSON inexistente: '$json_file'" >&2
        exit 2
    fi
    if ! report="$(<"$json_file")"; then
        echo "erro: não foi possível ler '$json_file'" >&2
        exit 2
    fi
else
    command -v cargo >/dev/null 2>&1 || { echo "erro: 'cargo' não encontrado no PATH" >&2; exit 2; }
    if ! report="$(cd -- "$root" && cargo llvm-cov report --json --summary-only --ignore-filename-regex "$IGNORE_REGEX")"; then
        echo "erro: 'cargo llvm-cov report' falhou (rode antes 'cargo llvm-cov ...' para gerar os dados)" >&2
        exit 2
    fi
fi

# Uma linha por arquivo: "<filename>\t<count>\t<covered>". Qualquer desvio do
# formato esperado vira erro do jq (exit != 0) e, aqui, exit 2.
if ! rows="$(jq -r '
    def nat: type == "number" and . == floor and . >= 0 and . < 1e12;
    def lines($where):
        if (type == "object" and (.count | nat) and (.covered | nat) and .covered <= .count)
        then . else error("summary.lines inválido em \($where)") end;
    if type != "object" or .type != "llvm.coverage.json.export" then error("type inesperado (esperado llvm.coverage.json.export)")
    elif (.data | type) != "array" or (.data | length) != 1 then error(".data deve ter exatamente 1 elemento")
    elif (.data[0].files | type) != "array" or (.data[0].files | length) == 0 then error(".data[0].files ausente ou vazio")
    else .data[0].files[]
        | if (type == "object" and (.filename | type) == "string" and (.filename | length) > 0
              and (.filename | test("[\t\n\r]") | not))
          then . else error("filename inválido") end
        | .filename as $f
        | (.summary.lines | lines($f)) as $l
        | [$f, ($l.count | tostring), ($l.covered | tostring)] | @tsv
    end
' <<<"$report" 2>&1)"; then
    echo "erro: resumo JSON do cargo-llvm-cov inválido: $rows" >&2
    exit 2
fi

violations=0
violation() {
    echo "VIOLAÇÃO: $*" >&2
    violations=$((violations + 1))
}

# check_trivial_main <caminho relativo>: aplica a guarda de "main.rs trivial"
# (ver cabeçalho). Arquivo inexistente não é checado (crate ainda sem binário).
check_trivial_main() {
    local rel="$1" f="$root/$1" code n fns mains
    if [[ -L "$f" ]]; then
        violation "main.rs excluído da cobertura é symlink: $rel"
        return
    fi
    [[ -e "$f" ]] || return 0
    if [[ ! -f "$f" || ! -r "$f" ]]; then
        violation "main.rs excluído da cobertura não é arquivo legível: $rel"
        return
    fi
    if grep -q '/\*' "$f"; then
        violation "main.rs excluído da cobertura tem comentário de bloco (/* */), não permitido: $rel"
    fi
    # Linhas de código: não vazias e que não começam com `//` (inclui //! e ///).
    code="$(grep -vE '^[[:space:]]*(//.*)?$' "$f" || true)"
    n=0
    [[ -z "$code" ]] || n="$(printf '%s\n' "$code" | wc -l)"
    n=$((n + 0))
    fns="$({ grep -oE '(^|[^A-Za-z0-9_])fn[[:space:]]+[A-Za-z_][A-Za-z0-9_]*' <<<"$code" || true; } | wc -l)"
    mains="$(grep -cE '(^|[^A-Za-z0-9_])fn[[:space:]]+main([^A-Za-z0-9_]|$)' <<<"$code" || true)"
    if [[ $((fns + 0)) -ne 1 || $((mains + 0)) -ne 1 ]]; then
        violation "main.rs excluído da cobertura precisa ter exatamente uma fn (a fn main); tem $((fns + 0)) fn: $rel"
    fi
    if grep -qE '(^|[^A-Za-z0-9_])(mod|impl|struct|enum|trait|union)([^A-Za-z0-9_]|$)|macro_rules!|include(_str|_bytes)?!' <<<"$code"; then
        violation "main.rs excluído da cobertura tem item não trivial (mod/impl/struct/enum/trait/union/macro_rules!/include!): $rel"
    fi
    if [[ "$n" -gt "$MAX_MAIN_CODE_LINES" ]]; then
        violation "main.rs excluído da cobertura tem $n linhas de código (máximo $MAX_MAIN_CODE_LINES): $rel"
    fi
}
for m in "${TRIVIAL_MAINS[@]}"; do
    check_trivial_main "$m"
done

# is_known <grupo>: o grupo é um crate encontrado no disco.
# O grupo vem de um caminho do relatório (não confiável): só formas de
# expansão única da chave. `[[ -v "ARR[$k]" ]]` e `$((ARR[$k]))` reavaliam o
# subscrito e, em bash < 5.2, executariam um `$(...)` contido na chave.
is_known() { [[ -n "${COUNT[$1]+x}" ]]; }

while IFS=$'\t' read -r file count covered; do
    [[ -n "$file" ]] || continue
    case "$file" in
        */./* | */../* | */. | */..)
            echo "erro: caminho não normalizado no relatório: '$file'" >&2
            exit 2 ;;
    esac
    if [[ "$file" == "$root"/* ]]; then
        rel="${file#"$root"/}"
    elif [[ "$file" == "$root_logical"/* ]]; then
        rel="${file#"$root_logical"/}"
    else
        violation "arquivo fora do workspace ($root): $file"
        continue
    fi
    case "$rel" in
        crates/*/*) seg="${rel#crates/}"; g="crates/${seg%%/*}" ;;
        design/gen/*) g="design/gen" ;;
        *) g="" ;;
    esac
    if [[ -z "$g" ]] || ! is_known "$g"; then
        violation "arquivo fora de crate conhecido (crates/<nome>/ com Cargo.toml ou design/gen/): $rel"
        continue
    fi
    n="${COUNT[$g]}"
    c="${COVERED[$g]}"
    COUNT[$g]=$((n + count))
    COVERED[$g]=$((c + covered))
done <<<"$rows"

# pct <covered> <count>: percentual com 2 casas, truncado (sem ponto flutuante).
pct() {
    local bp=$(($1 * 10000 / $2))
    printf '%d.%02d%%' $((bp / 100)) $((bp % 100))
}

total_count=0
total_covered=0
printf '%-28s %10s %10s %9s  %s\n' "crate" "linhas" "cobertas" "%" "situação"
for g in "${groups[@]}"; do
    n="${COUNT[$g]}"
    c="${COVERED[$g]}"
    total_count=$((total_count + n))
    total_covered=$((total_covered + c))
    if [[ "$n" -eq 0 ]]; then
        printf '%-28s %10s %10s %9s  %s\n' "$g" 0 0 "-" "n/a (sem linhas instrumentáveis)"
    elif ((c * 100 >= MIN_PCT * n)); then
        printf '%-28s %10d %10d %9s  %s\n' "$g" "$n" "$c" "$(pct "$c" "$n")" "ok"
    else
        printf '%-28s %10d %10d %9s  %s\n' "$g" "$n" "$c" "$(pct "$c" "$n")" "FALHA (< $MIN_PCT%)"
        violation "crate '$g' com cobertura de linhas $(pct "$c" "$n") ($c/$n), mínimo $MIN_PCT%"
    fi
done
if [[ "$total_count" -gt 0 ]]; then
    printf '%-28s %10d %10d %9s\n' "TOTAL (crates)" "$total_count" "$total_covered" "$(pct "$total_covered" "$total_count")"
    if ((total_covered * 100 < MIN_PCT * total_count)); then
        violation "total do workspace com cobertura de linhas $(pct "$total_covered" "$total_count"), mínimo $MIN_PCT%"
    fi
fi

if [[ "$violations" -gt 0 ]]; then
    echo "check-coverage: $violations violação(ões)" >&2
    exit 1
fi
echo "check-coverage: ok (${#groups[@]} crates, mínimo $MIN_PCT% de linhas por crate)"
