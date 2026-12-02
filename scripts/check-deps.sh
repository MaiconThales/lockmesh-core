#!/usr/bin/env bash
# Regra de dependência entre crates do Lockmesh (plan.md §1, tarefa C-004).
#
# Lê o grafo DECLARADO via `cargo metadata --no-deps` e trata a tabela ALLOWED
# abaixo como allowlist. Considera dependências normais, de dev e de build,
# inclusive as condicionadas a target e as renomeadas (`.name` é sempre o nome
# real do pacote).
#
# Modos:
#   check-deps.sh [--manifest-path <Cargo.toml>]
#       Workspace do lockmesh-core. Dependência INTERNA = nome `vault-*`, OU
#       membro do workspace, OU chave da tabela ALLOWED (ex.: o gerador
#       `lockmesh-tokens-gen`). Para toda dependência interna:
#         - a aresta precisa constar da tabela ALLOWED (senão violação);
#         - ela precisa ser `path` (`source == null`) e o caminho precisa ficar
#           dentro do `workspace_root` (registry, git ou path externo =
#           violação).
#       Um membro do workspace fora da tabela também é violação (falha fechada:
#       atualize o plan.md antes de criar crate novo).
#   check-deps.sh --consumer [--manifest-path <Cargo.toml>]
#       Workspace consumidor externo (lockmesh-desktop, vault-ffi do app). Os
#       nomes de crates do core vêm das chaves de ALLOWED (sem depender de
#       prefixo). Uma dependência com nome do core precisa ser `vault-engine` ou
#       `vault-tokens` e vir de uma origem confiável, definida por variável de
#       ambiente (não há valor padrão presumido):
#         LOCKMESH_CORE_PATH  checkout local do lockmesh-core: aceita dep `path`
#                             cujo caminho fique dentro deste diretório.
#         LOCKMESH_CORE_GIT   URL do repositório do core: aceita dep `git` cuja
#                             URL (sem o prefixo `git+` e sem o sufixo
#                             `?branch=`/`?tag=`/`?rev=` gerado pelo cargo) seja
#                             exatamente igual a esta (sem normalizar `.git`,
#                             barra final, query ou fragmento).
#       Se nenhuma das duas estiver definida e houver dep em vault-engine ou
#       vault-tokens, o script falha com exit 2. Dependência de registry nunca é
#       aceita. Deps entre membros do próprio workspace consumidor (ex.:
#       app -> vault-ffi, por path dentro do workspace consumidor) são
#       ignoradas, exceto se o nome for de crate do core (um membro local
#       chamado `vault-engine` não sombreia a regra). Qualquer outro `vault-*`
#       fora da tabela ALLOWED é violação (falha fechada por prefixo).
#
# LIMITAÇÃO CONHECIDA ([patch] e [replace]): `cargo metadata --no-deps` não
# expõe as seções `[patch]`/`[replace]` nem resolve o grafo; o script só vê a
# dependência declarada. Assim, um consumidor com
#   vault-engine = { git = "<LOCKMESH_CORE_GIT>" }
#   [patch."<LOCKMESH_CORE_GIT>"] vault-engine = { path = "/outro/lugar" }
# passa aqui. O mesmo vale para `[patch]` em `.cargo/config.toml`. Um patch
# sobre dep de registry é pego indiretamente (a dep declarada é registry, que
# já é violação). Mitigação hoje: só revisão manual de `[patch]`/`[replace]`
# (manifesto e `.cargo/config.toml`) no consumidor. Fechar a lacuna exige uma
# checagem sobre o grafo RESOLVIDO (metadata sem --no-deps / Cargo.lock).
#
# Saída: 0 = ok; 1 = violação da regra; 2 = erro de uso, de configuração ou de
# ferramenta.
# --- Versão do bash -----------------------------------------------------------
# Exige bash >= 4.3 (`declare -A`). Sintaxe compatível
# com bash 3.2 e com sh (POSIX) para chegar até aqui em shells antigos (ex.:
# /bin/bash 3.2 do macOS) e falhar com mensagem clara (exit 2).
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
# CDPATH faria `cd <relativo>` (ex.: em canon() com LOCKMESH_CORE_PATH
# relativa) ir para outro diretório e imprimir o caminho.
unset CDPATH

set -euo pipefail
# Nota: `${arr[@]+"${arr[@]}"}` nas expansões de array que podem estar vazias:
# no bash 4.3, `"${arr[@]}"` vazio com `set -u` dá "unbound variable".
# Teste de chave em array associativo SÓ com `${ARR[$k]+x}` (expansão única):
# `[[ -v "ARR[$k]" ]]` e `$((ARR[$k]))` reavaliam o subscrito e, em bash 4.3..5.1
# (ou com BASH_COMPAT<=51), executariam um `$(...)` contido na chave. As chaves
# vêm do `cargo metadata` (o cargo rejeita `$` em nomes), mas o script não
# depende disso.

usage() {
    echo "uso: [LOCKMESH_CORE_PATH=<dir>] [LOCKMESH_CORE_GIT=<url>] $0 [--consumer] [--manifest-path <Cargo.toml>]" >&2
    exit 2
}

mode="core"
manifest_args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --consumer) mode="consumer"; shift ;;
        --manifest-path)
            [[ $# -ge 2 ]] || usage
            manifest_args=(--manifest-path "$2"); shift 2 ;;
        -h|--help) usage ;;
        *) echo "argumento desconhecido: $1" >&2; usage ;;
    esac
done

for tool in cargo jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "erro: '$tool' não encontrado no PATH" >&2; exit 2; }
done

# Allowlist do plan.md §1. Valor = dependências internas permitidas (separadas
# por espaço). Chave presente com valor vazio = nenhuma dependência interna.
declare -A ALLOWED=(
    [vault-engine]="vault-core vault-sync vault-store vault-transport vault-kdbx"
    [vault-sync]="vault-core vault-format"
    [vault-format]="vault-crypto vault-core"
    [vault-kdbx]="vault-core"
    [vault-store]="vault-format"
    [vault-transport]="vault-store"
    [vault-cli]="vault-engine"
    [vault-core]=""
    [vault-crypto]=""
    [vault-tokens]=""
    # Gerador de tokens (design/gen, plan.md §1 e C-009). Não consta da tabela
    # de regra do plan; ferramenta de build, não pode depender de nenhum crate
    # interno, e nenhum crate pode depender dele.
    [lockmesh-tokens-gen]=""
)
CONSUMER_ALLOWED="vault-engine vault-tokens"

# canon <dir>: caminho absoluto canônico (symlinks resolvidos), ou falha se o
# diretório não existir. Portável (não depende de `realpath -m`).
canon() {
    [[ -n "$1" && -d "$1" ]] || return 1
    (cd -- "$1" 2>/dev/null && pwd -P)
}

# inside <caminho canônico> <raiz canônica>: o caminho é a raiz ou fica abaixo
# dela. A barra final impede que `/x/core-evil` case com `/x/core`.
inside() {
    [[ "$1" == "$2" || "$1" == "$2"/* ]]
}

# git_url <source>: "git+URL[?branch=|?tag=|?rev=<ref>]" -> "URL". Remove só
# o sufixo de referência que o próprio cargo acrescenta; qualquer outra query
# ou fragmento (ex.: "URL?x=1", "URL#frag") fica na URL e, portanto, não casa
# com LOCKMESH_CORE_GIT (falha fechada).
git_url() {
    local u="${1#git+}"
    local re='^(.*)\?(branch|tag|rev)=[^?#]*$'
    if [[ "$u" =~ $re ]]; then u="${BASH_REMATCH[1]}"; fi
    printf '%s' "$u"
}

contains() { # contains "<lista separada por espaço>" <item>
    local item
    for item in $1; do [[ "$item" == "$2" ]] && return 0; done
    return 1
}

if ! metadata="$(cargo metadata --format-version 1 --no-deps --offline ${manifest_args[@]+"${manifest_args[@]}"})"; then
    echo "erro: 'cargo metadata' falhou" >&2
    exit 2
fi

if ! ws_root_raw="$(jq -er '.workspace_root' <<<"$metadata")"; then
    echo "erro: 'workspace_root' ausente no metadata" >&2
    exit 2
fi
if ! ws_root="$(canon "$ws_root_raw")"; then
    echo "erro: workspace_root inválido: $ws_root_raw" >&2
    exit 2
fi

# Uma linha por membro: "M<TAB>pacote". Uma linha por dependência:
# "D<TAB>pacote<TAB>dependência<TAB>kind<TAB>target<TAB>source<TAB>path".
# Campos nulos viram "-": tab é espaço em branco para o `read`, e campos vazios
# consecutivos seriam colapsados, deslocando os seguintes.
if ! edges="$(jq -r '
    .workspace_members as $members
    | .packages[]
    | select(.id as $id | $members | index($id))
    | (["M", .name] | @tsv),
      (.name as $pkg | .dependencies[]
        | ["D", $pkg, .name, (.kind // "normal"), (.target // "-"),
           (.source // "-"), (.path // "-")] | @tsv)
' <<<"$metadata")"; then
    echo "erro: 'jq' falhou ao ler o metadata" >&2
    exit 2
fi

declare -A MEMBERS=()
while IFS=$'\t' read -r tag pkg _; do
    if [[ "${tag:-}" == "M" ]]; then MEMBERS["$pkg"]=1; fi
done <<<"$edges"

# Origens confiáveis do core no modo consumidor (validadas só se usadas).
core_path=""
core_git="${LOCKMESH_CORE_GIT-}"
if [[ "$mode" == "consumer" && -n "${LOCKMESH_CORE_PATH+x}" ]]; then
    if ! core_path="$(canon "$LOCKMESH_CORE_PATH")"; then
        echo "erro: LOCKMESH_CORE_PATH não é um diretório existente: '${LOCKMESH_CORE_PATH}'" >&2
        exit 2
    fi
fi
if [[ "$mode" == "consumer" && -n "${LOCKMESH_CORE_GIT+x}" && -z "$core_git" ]]; then
    echo "erro: LOCKMESH_CORE_GIT definida mas vazia" >&2
    exit 2
fi

# describe_source <source> <path>: texto curto para mensagens.
describe_source() {
    if [[ "$1" == "-" ]]; then
        echo "path $2"
    elif [[ "$1" == git+* ]]; then
        echo "git $(git_url "$1")"
    else
        echo "registry ${1#registry+}"
    fi
}

violations=0
members=0
violation() {
    echo "VIOLAÇÃO: $*" >&2
    violations=$((violations + 1))
}

while IFS=$'\t' read -r tag pkg dep kind target source dpath; do
    [[ -n "${tag:-}" ]] || continue
    if [[ "$tag" == "M" ]]; then
        members=$((members + 1))
        if [[ "$mode" == "core" && -z "${ALLOWED[$pkg]+x}" ]]; then
            violation "crate '$pkg' do workspace não consta da regra de dependência (plan.md §1)"
        fi
        continue
    fi
    where="$kind"
    [[ "$target" == "-" ]] || where="$kind, target $target"

    if [[ "$mode" == "core" ]]; then
        # Dependência interna: prefixo vault-*, membro do workspace ou chave da tabela.
        if [[ "$dep" != vault-* && -z "${MEMBERS[$dep]+x}" && -z "${ALLOWED[$dep]+x}" ]]; then
            continue
        fi
        # Crate fora da tabela já foi reportado na linha "M"; não aceita nenhuma aresta.
        if ! contains "${ALLOWED[$pkg]-}" "$dep"; then
            violation "$pkg -> $dep ($where): permitido para $pkg: ${ALLOWED[$pkg]:-(nenhuma dependência interna)}"
        fi
        # Origem: só path dentro do workspace.
        if [[ "$source" != "-" ]]; then
            violation "$pkg -> $dep ($where): dependência interna precisa ser 'path' dentro do workspace, mas é $(describe_source "$source" "$dpath")"
        elif [[ "$dpath" == "-" ]]; then
            violation "$pkg -> $dep ($where): dependência interna sem 'path' no metadata"
        else
            if ! real="$(canon "$dpath")"; then
                violation "$pkg -> $dep ($where): path inexistente: $dpath"
            elif ! inside "$real" "$ws_root"; then
                violation "$pkg -> $dep ($where): path fora do workspace ($ws_root): $real"
            fi
        fi
        continue
    fi

    # Modo consumidor: nomes do core = chaves de ALLOWED. Além disso, falha
    # fechada para qualquer `vault-*` fora da tabela (tabela desatualizada não
    # deixa passar crate novo do core), exceto membro local do próprio
    # workspace consumidor por path dentro dele (ex.: app -> vault-ffi).
    if [[ -z "${ALLOWED[$dep]+x}" ]]; then
        [[ "$dep" == vault-* ]] || continue
        if [[ -n "${MEMBERS[$dep]+x}" && "$source" == "-" && "$dpath" != "-" ]] \
            && real="$(canon "$dpath")" && inside "$real" "$ws_root"; then
            continue
        fi
        violation "$pkg -> $dep ($where): 'vault-*' fora da regra (não é crate conhecido do core nem membro local por path): $(describe_source "$source" "$dpath")"
        continue
    fi
    if ! contains "$CONSUMER_ALLOWED" "$dep"; then
        violation "$pkg -> $dep ($where): consumidor externo só pode depender de: $CONSUMER_ALLOWED"
        continue
    fi
    if [[ -z "$core_path" && -z "$core_git" ]]; then
        echo "erro: $pkg -> $dep ($where): defina LOCKMESH_CORE_PATH (checkout local do core) ou LOCKMESH_CORE_GIT (URL do repositório do core) para validar a origem" >&2
        exit 2
    fi
    if [[ "$source" == "-" ]]; then
        if [[ -z "$core_path" ]]; then
            violation "$pkg -> $dep ($where): dep 'path' ($dpath) mas LOCKMESH_CORE_PATH não está definida"
        elif ! real="$(canon "$dpath")"; then
            violation "$pkg -> $dep ($where): path inexistente: $dpath"
        elif ! inside "$real" "$core_path"; then
            violation "$pkg -> $dep ($where): path fora do checkout do core ($core_path): $real"
        fi
    elif [[ "$source" == git+* ]]; then
        url="$(git_url "$source")"
        if [[ -z "$core_git" ]]; then
            violation "$pkg -> $dep ($where): dep 'git' ($url) mas LOCKMESH_CORE_GIT não está definida"
        elif [[ "$url" != "$core_git" ]]; then
            violation "$pkg -> $dep ($where): git de origem não confiável: '$url' (esperado '$core_git')"
        fi
    else
        violation "$pkg -> $dep ($where): origem não aceita para crate do core: $(describe_source "$source" "$dpath")"
    fi
done <<<"$edges"

if [[ "$members" -eq 0 ]]; then
    echo "erro: nenhum membro de workspace encontrado no metadata" >&2
    exit 2
fi

if [[ "$violations" -gt 0 ]]; then
    echo "check-deps ($mode): $violations violação(ões) da regra de dependência" >&2
    exit 1
fi
echo "check-deps ($mode): ok ($members crates verificados)"
