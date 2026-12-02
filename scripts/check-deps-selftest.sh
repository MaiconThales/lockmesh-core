#!/usr/bin/env bash
# Autoteste de scripts/check-deps.sh (tarefa C-004).
#
# Copia o workspace (sem target/ e .git/) para um diretório temporário, injeta
# dependências proibidas e confirma que o check-deps falha com exit 1 E aponta
# a aresta ofensora (exit 2 = erro de ferramenta não conta como detecção).
# Também confirma que a cópia intacta passa (controle positivo).
# Nada é alterado no repositório real.
#
# Os casos marcados "LIMITAÇÃO CONHECIDA" documentam o que o check-deps NÃO
# detecta (ver cabeçalho do check-deps.sh); se um dia passarem a ser detectados,
# o caso falha e deve ser convertido em caso de detecção.
# --- Versão do bash -----------------------------------------------------------
# Exige bash >= 4.3 (`declare -A`, `[[ -v "ARRAY[chave]" ]]`). Sintaxe compatível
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
# CDPATH desviaria o `cd` relativo do cálculo de ROOT abaixo.
unset CDPATH

set -euo pipefail

# Hermético: as origens do core no modo consumidor vêm só de cada caso.
unset LOCKMESH_CORE_PATH LOCKMESH_CORE_GIT LOCKMESH_BASH_MIN_MAJOR

SELF="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK="$ROOT/scripts/check-deps.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/check-deps-selftest.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

failures=0
case_no=0

# fresh_copy: cria uma cópia nova do workspace e a deixa em $c (sem subshell,
# para que $case_no avance de verdade).
fresh_copy() {
    case_no=$((case_no + 1))
    c="$WORK/case$case_no/core"
    mkdir -p "$c"
    tar -C "$ROOT" --exclude=./target --exclude=./.git -cf - . | tar -C "$c" -xf -
}

# expect <descrição> <exit esperado> <padrão esperado na saída ou ""> [VAR=valor ...] -- <args do check-deps>
expect() {
    local desc="$1" want_rc="$2" want_pat="$3"
    shift 3
    local envs=()
    while [[ $# -gt 0 && "$1" != "--" ]]; do envs+=("$1"); shift; done
    [[ $# -gt 0 ]] || { echo "selftest: expect sem '--' em '$desc'" >&2; exit 2; }
    shift
    expect_cmd "$desc" "$want_rc" "$want_pat" ${envs[@]+"${envs[@]}"} -- "$CHECK" "$@"
}

# expect_cmd <descrição> <exit esperado> <padrão ou ""> [VAR=valor ...] -- <comando e args>
# Como `expect`, mas com o comando explícito (ex.: `sh "$CHECK"`).
expect_cmd() {
    local desc="$1" want_rc="$2" want_pat="$3"
    shift 3
    local envs=()
    while [[ $# -gt 0 && "$1" != "--" ]]; do envs+=("$1"); shift; done
    [[ $# -gt 0 ]] || { echo "selftest: expect_cmd sem '--' em '$desc'" >&2; exit 2; }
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

append() { printf '%s\n' "$2" >>"$1"; }

# replace_line <arquivo> <linha exata> <nova linha>: troca uma linha inteira
# (evita chave TOML duplicada, que daria exit 2 em vez de testar a regra).
replace_line() {
    local f="$1" old="$2" new="$3" tmp
    grep -qxF -- "$old" "$f" || { echo "selftest: linha não encontrada em $f: $old" >&2; exit 2; }
    tmp="$f.tmp"
    awk -v old="$old" -v new="$new" '$0 == old { print new; next } { print }' "$f" >"$tmp"
    mv "$tmp" "$f"
}

# stub_crate <dir> <nome>: crate avulso (sem herança de workspace) fora do core,
# usado como "cópia maliciosa" de um crate do core.
stub_crate() {
    mkdir -p "$1/src"
    printf '%s\n' '//! stub externo' >"$1/src/lib.rs"
    printf '%s\n' '[package]' "name = \"$2\"" 'version = "0.1.0"' 'edition = "2024"' 'publish = false' >"$1/Cargo.toml"
}

# consumer_pkg <dir> <bloco de dependências>: cria um consumidor de pacote único.
consumer_pkg() {
    mkdir -p "$1/src"
    printf '%s\n' 'fn main() {}' >"$1/src/main.rs"
    printf '%s\n' '[package]' 'name = "consumidor"' 'version = "0.1.0"' 'edition = "2024"' \
        'publish = false' '' '[workspace]' '' "$2" >"$1/Cargo.toml"
}

# 0. Controle positivo: cópia intacta passa.
fresh_copy
expect "cópia intacta passa" 0 "check-deps (core): ok" -- --manifest-path "$c/Cargo.toml"

# 1. vault-core não pode depender de nenhum vault-*.
fresh_copy
append "$c/crates/vault-core/Cargo.toml" 'vault-tokens = { path = "../vault-tokens" }'
expect "vault-core -> vault-tokens" 1 "vault-core -> vault-tokens (normal)" -- --manifest-path "$c/Cargo.toml"

# 1b. vault-core -> vault-format (cria ciclo; o metadata --no-deps não resolve,
#     então a detecção tem de vir do check-deps com exit 1, não do cargo).
fresh_copy
append "$c/crates/vault-core/Cargo.toml" 'vault-format = { path = "../vault-format" }'
expect "vault-core -> vault-format (ciclo)" 1 "vault-core -> vault-format (normal)" -- --manifest-path "$c/Cargo.toml"

# 2. vault-crypto não pode depender de nenhum vault-* (dependência renomeada).
fresh_copy
append "$c/crates/vault-crypto/Cargo.toml" 'dominio = { package = "vault-core", path = "../vault-core" }'
expect "vault-crypto -> vault-core (renomeada)" 1 "vault-crypto -> vault-core (normal)" -- --manifest-path "$c/Cargo.toml"

# 3. vault-tokens não pode depender de nenhum vault-*.
fresh_copy
append "$c/crates/vault-tokens/Cargo.toml" 'vault-core = { path = "../vault-core" }'
expect "vault-tokens -> vault-core" 1 "vault-tokens -> vault-core (normal)" -- --manifest-path "$c/Cargo.toml"

# 4. dev-dependency proibida também conta.
fresh_copy
append "$c/crates/vault-core/Cargo.toml" $'\n[dev-dependencies]\nvault-crypto = { path = "../vault-crypto" }'
expect "vault-core -> vault-crypto (dev)" 1 "vault-core -> vault-crypto (dev)" -- --manifest-path "$c/Cargo.toml"

# 5. dependência condicionada a target também conta.
fresh_copy
append "$c/crates/vault-store/Cargo.toml" $'\n[target.\'cfg(unix)\'.dependencies]\nvault-core = { path = "../vault-core" }'
expect "vault-store -> vault-core (target cfg(unix))" 1 "vault-store -> vault-core (normal, target cfg(unix))" -- --manifest-path "$c/Cargo.toml"

# 6. atalho proibido: vault-engine -> vault-format (não está na allowlist).
fresh_copy
append "$c/crates/vault-engine/Cargo.toml" 'vault-format = { path = "../vault-format" }'
expect "vault-engine -> vault-format" 1 "vault-engine -> vault-format (normal)" -- --manifest-path "$c/Cargo.toml"

# 7. crate novo fora da tabela falha fechado.
fresh_copy
mkdir -p "$c/crates/vault-extra/src"
append "$c/crates/vault-extra/src/lib.rs" '//! crate de teste'
cat >"$c/crates/vault-extra/Cargo.toml" <<'EOF'
[package]
name = "vault-extra"
version = "0.1.0"
edition = "2024"
publish = false

[dependencies]
EOF
expect "crate vault-extra fora da tabela" 1 "crate 'vault-extra' do workspace não consta" -- --manifest-path "$c/Cargo.toml"

# 8. Consumidor externo: só vault-engine e vault-tokens.
fresh_copy
consumer="$WORK/case$case_no/consumer"
mkdir -p "$consumer/src"
append "$consumer/src/main.rs" 'fn main() {}'
cat >"$consumer/Cargo.toml" <<'EOF'
[package]
name = "consumidor"
version = "0.1.0"
edition = "2024"
publish = false

[workspace]

[dependencies]
vault-engine = { path = "../core/crates/vault-engine" }
vault-tokens = { path = "../core/crates/vault-tokens" }
EOF
expect "consumidor só com engine/tokens passa" 0 "check-deps (consumer): ok" LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$consumer/Cargo.toml"
append "$consumer/Cargo.toml" 'vault-format = { path = "../core/crates/vault-format" }'
expect "consumidor -> vault-format" 1 "consumidor -> vault-format (normal)" LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$consumer/Cargo.toml"

# 8b. Consumidor com membro local vault-* (app -> vault-ffi -> vault-engine)
#     passa; vault-ffi -> vault-core não.
fresh_copy
ws="$WORK/case$case_no/consumer-ws"
mkdir -p "$ws/app/src" "$ws/vault-ffi/src"
append "$ws/app/src/main.rs" 'fn main() {}'
append "$ws/vault-ffi/src/lib.rs" '//! ffi de teste'
printf '%s\n' '[workspace]' 'resolver = "2"' 'members = ["app", "vault-ffi"]' >"$ws/Cargo.toml"
printf '%s\n' '[package]' 'name = "app"' 'version = "0.1.0"' 'edition = "2024"' 'publish = false' '' \
    '[dependencies]' 'vault-ffi = { path = "../vault-ffi" }' >"$ws/app/Cargo.toml"
printf '%s\n' '[package]' 'name = "vault-ffi"' 'version = "0.1.0"' 'edition = "2024"' 'publish = false' '' \
    '[dependencies]' 'vault-engine = { path = "../../core/crates/vault-engine" }' >"$ws/vault-ffi/Cargo.toml"
expect "consumidor com membro local vault-ffi passa" 0 "check-deps (consumer): ok" LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$ws/Cargo.toml"
append "$ws/vault-ffi/Cargo.toml" 'vault-core = { path = "../../core/crates/vault-core" }'
expect "vault-ffi -> vault-core (consumidor)" 1 "vault-ffi -> vault-core (normal)" LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$ws/Cargo.toml"

# --- M1: dependência interna sem prefixo vault-* (modo core) ---------------

# 10. vault-core -> lockmesh-tokens-gen: membro/chave da tabela, sem prefixo.
fresh_copy
append "$c/crates/vault-core/Cargo.toml" 'lockmesh-tokens-gen = { path = "../../design/gen" }'
expect "vault-core -> lockmesh-tokens-gen (sem prefixo vault-*)" 1 "vault-core -> lockmesh-tokens-gen (normal)" -- --manifest-path "$c/Cargo.toml"

# 10b. Idem como build-dependency.
fresh_copy
append "$c/crates/vault-crypto/Cargo.toml" $'\n[build-dependencies]\nlockmesh-tokens-gen = { path = "../../design/gen" }'
expect "vault-crypto -> lockmesh-tokens-gen (build)" 1 "vault-crypto -> lockmesh-tokens-gen (build)" -- --manifest-path "$c/Cargo.toml"

# --- M2: origem das dependências internas (modo core) -----------------------
# Usam a aresta PERMITIDA vault-sync -> vault-core, para que a falha venha da
# checagem de origem e não da allowlist.
SYNC_CORE='vault-core = { path = "../vault-core" }'

# 11. Registry.
fresh_copy
replace_line "$c/crates/vault-sync/Cargo.toml" "$SYNC_CORE" 'vault-core = "0.1"'
expect "core: vault-sync -> vault-core via registry" 1 "vault-sync -> vault-core (normal): dependência interna precisa ser 'path' dentro do workspace, mas é registry" -- --manifest-path "$c/Cargo.toml"

# 12. Git.
fresh_copy
replace_line "$c/crates/vault-sync/Cargo.toml" "$SYNC_CORE" 'vault-core = { git = "https://example.invalid/fork/lockmesh-core.git", rev = "0123456" }'
expect "core: vault-sync -> vault-core via git" 1 "vault-sync -> vault-core (normal): dependência interna precisa ser 'path' dentro do workspace, mas é git https://example.invalid/fork/lockmesh-core.git" -- --manifest-path "$c/Cargo.toml"

# 13. Path externo com prefixo irmão (".../core-outside" não está dentro de ".../core").
fresh_copy
stub_crate "$WORK/case$case_no/core-outside/vault-core" vault-core
replace_line "$c/crates/vault-sync/Cargo.toml" "$SYNC_CORE" "vault-core = { path = \"$WORK/case$case_no/core-outside/vault-core\" }"
expect "core: vault-sync -> vault-core via path externo (prefixo irmão)" 1 "vault-sync -> vault-core (normal): path fora do workspace" -- --manifest-path "$c/Cargo.toml"

# 13b. Diretório do crate trocado por symlink para fora do workspace: o
#      caminho declarado parece interno, mas o canônico está fora.
fresh_copy
stub_crate "$WORK/case$case_no/fora/vault-core" vault-core
rm -rf "$c/crates/vault-core"
ln -s "$WORK/case$case_no/fora/vault-core" "$c/crates/vault-core"
expect "core: crates/vault-core é symlink para fora" 1 "vault-sync -> vault-core (normal): path fora do workspace" -- --manifest-path "$c/Cargo.toml"

# 14. Build-dependency externa numa aresta permitida também é checada.
#     (o cargo exige origem única por dep, então a normal sai e entra a de build.)
fresh_copy
replace_line "$c/crates/vault-sync/Cargo.toml" "$SYNC_CORE" ''
append "$c/crates/vault-sync/Cargo.toml" $'\n[build-dependencies]\nvault-core = { git = "https://example.invalid/x.git" }'
expect "core: vault-sync -> vault-core (build) via git" 1 "vault-sync -> vault-core (build): dependência interna precisa ser 'path'" -- --manifest-path "$c/Cargo.toml"

# --- Modo consumidor: M1 e M2 ------------------------------------------------
fresh_copy
CORE_GIT_URL="https://example.invalid/lockmesh/lockmesh-core.git"
base="$WORK/case$case_no"

# 15. Sem LOCKMESH_CORE_PATH nem LOCKMESH_CORE_GIT => exit 2 com mensagem clara.
consumer_pkg "$base/c-noenv" $'[dependencies]\nvault-engine = { path = "../core/crates/vault-engine" }'
expect "consumidor sem LOCKMESH_CORE_* => exit 2" 2 "defina LOCKMESH_CORE_PATH" -- --consumer --manifest-path "$base/c-noenv/Cargo.toml"

# 16. Registry (vault-engine = "0.1") nunca é aceito.
consumer_pkg "$base/c-reg" $'[dependencies]\nvault-engine = "0.1"'
expect "consumidor -> vault-engine via registry" 1 "consumidor -> vault-engine (normal): origem não aceita para crate do core: registry" \
    LOCKMESH_CORE_PATH="$c" LOCKMESH_CORE_GIT="$CORE_GIT_URL" -- --consumer --manifest-path "$base/c-reg/Cargo.toml"

# 16b. Patch sobre registry: o [patch] não aparece, mas a dep declarada é
#      registry e já é violação.
consumer_pkg "$base/c-reg-patch" $'[dependencies]\nvault-engine = "0.1"\n\n[patch.crates-io]\nvault-engine = { path = "../core/crates/vault-engine" }'
expect "consumidor -> vault-engine registry + [patch.crates-io]" 1 "consumidor -> vault-engine (normal): origem não aceita para crate do core: registry" \
    LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$base/c-reg-patch/Cargo.toml"

# 17. Git com URL exata passa; URL diferente falha; git sem LOCKMESH_CORE_GIT falha.
consumer_pkg "$base/c-git" "$(printf '[dependencies]\nvault-engine = { git = "%s", rev = "0123456" }' "$CORE_GIT_URL")"
expect "consumidor -> vault-engine via git com URL exata passa" 0 "check-deps (consumer): ok" \
    LOCKMESH_CORE_GIT="$CORE_GIT_URL" -- --consumer --manifest-path "$base/c-git/Cargo.toml"
expect "consumidor -> vault-engine via git com URL diferente" 1 "git de origem não confiável: '$CORE_GIT_URL'" \
    LOCKMESH_CORE_GIT="${CORE_GIT_URL%.git}" -- --consumer --manifest-path "$base/c-git/Cargo.toml"
expect "consumidor -> vault-engine via git sem LOCKMESH_CORE_GIT" 1 "dep 'git' ($CORE_GIT_URL) mas LOCKMESH_CORE_GIT não está definida" \
    LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$base/c-git/Cargo.toml"

# 17b. Query/fragmento extra na URL não casa com a URL confiável.
consumer_pkg "$base/c-git-query" "$(printf '[dependencies]\nvault-engine = { git = "%s?x=1" }' "$CORE_GIT_URL")"
expect "consumidor -> vault-engine via git com query extra" 1 "git de origem não confiável: '$CORE_GIT_URL?x=1'" \
    LOCKMESH_CORE_GIT="$CORE_GIT_URL" -- --consumer --manifest-path "$base/c-git-query/Cargo.toml"
consumer_pkg "$base/c-git-frag" "$(printf '[dependencies]\nvault-engine = { git = "%s#frag", tag = "v1" }' "$CORE_GIT_URL")"
expect "consumidor -> vault-engine via git com fragmento" 1 "git de origem não confiável: '$CORE_GIT_URL#frag'" \
    LOCKMESH_CORE_GIT="$CORE_GIT_URL" -- --consumer --manifest-path "$base/c-git-frag/Cargo.toml"
consumer_pkg "$base/c-git-branch" "$(printf '[dependencies]\nvault-engine = { git = "%s", branch = "main" }' "$CORE_GIT_URL")"
expect "consumidor -> vault-engine via git exato com branch passa" 0 "check-deps (consumer): ok" \
    LOCKMESH_CORE_GIT="$CORE_GIT_URL" -- --consumer --manifest-path "$base/c-git-branch/Cargo.toml"

# 18. Path externo ao checkout do core (prefixo irmão) e path sem LOCKMESH_CORE_PATH.
stub_crate "$base/core-outside/vault-engine" vault-engine
consumer_pkg "$base/c-extpath" $'[dependencies]\nvault-engine = { path = "../core-outside/vault-engine" }'
expect "consumidor -> vault-engine via path externo (prefixo irmão)" 1 "consumidor -> vault-engine (normal): path fora do checkout do core" \
    LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$base/c-extpath/Cargo.toml"
consumer_pkg "$base/c-path-noenv" $'[dependencies]\nvault-engine = { path = "../core/crates/vault-engine" }'
expect "consumidor -> vault-engine via path só com LOCKMESH_CORE_GIT" 1 "mas LOCKMESH_CORE_PATH não está definida" \
    LOCKMESH_CORE_GIT="$CORE_GIT_URL" -- --consumer --manifest-path "$base/c-path-noenv/Cargo.toml"

# 19. Build-dependency: crate proibido e origem externa.
consumer_pkg "$base/c-build" $'[build-dependencies]\nvault-core = { path = "../core/crates/vault-core" }'
expect "consumidor -> vault-core (build)" 1 "consumidor -> vault-core (build): consumidor externo só pode depender de" \
    LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$base/c-build/Cargo.toml"
consumer_pkg "$base/c-build-ext" $'[build-dependencies]\nvault-tokens = { git = "https://example.invalid/outro.git" }'
expect "consumidor -> vault-tokens (build) via git externo" 1 "consumidor -> vault-tokens (build): git de origem não confiável" \
    LOCKMESH_CORE_GIT="$CORE_GIT_URL" -- --consumer --manifest-path "$base/c-build-ext/Cargo.toml"

# 20. M1 no consumidor: nome do core sem prefixo vault-* (chave de ALLOWED).
consumer_pkg "$base/c-gen" $'[dependencies]\nlockmesh-tokens-gen = { path = "../core/design/gen" }'
expect "consumidor -> lockmesh-tokens-gen (sem prefixo)" 1 "consumidor -> lockmesh-tokens-gen (normal): consumidor externo só pode depender de" \
    LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$base/c-gen/Cargo.toml"

# 21. Membro local chamado vault-engine não sombreia o core.
ws="$base/c-shadow"
mkdir -p "$ws/app/src" "$ws/vault-engine/src"
append "$ws/app/src/main.rs" 'fn main() {}'
append "$ws/vault-engine/src/lib.rs" '//! engine falso'
printf '%s\n' '[workspace]' 'resolver = "2"' 'members = ["app", "vault-engine"]' >"$ws/Cargo.toml"
printf '%s\n' '[package]' 'name = "app"' 'version = "0.1.0"' 'edition = "2024"' 'publish = false' '' \
    '[dependencies]' 'vault-engine = { path = "../vault-engine" }' >"$ws/app/Cargo.toml"
printf '%s\n' '[package]' 'name = "vault-engine"' 'version = "0.1.0"' 'edition = "2024"' 'publish = false' >"$ws/vault-engine/Cargo.toml"
expect "consumidor com membro local 'vault-engine' (sombra)" 1 "app -> vault-engine (normal): path fora do checkout do core" \
    LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$ws/Cargo.toml"

# 21b. Falha fechada por prefixo: vault-* fora da tabela (crate novo do core
#      ainda não listado, ou qualquer vault-* externo) é violação.
stub_crate "$base/core-outside/vault-novo" vault-novo
consumer_pkg "$base/c-prefix" $'[dependencies]\nvault-novo = { path = "../core-outside/vault-novo" }'
expect "consumidor -> vault-novo (vault-* fora da tabela)" 1 "consumidor -> vault-novo (normal): 'vault-*' fora da regra" \
    LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$base/c-prefix/Cargo.toml"
consumer_pkg "$base/c-prefix-reg" $'[build-dependencies]\nvault-novo = "0.1"'
expect "consumidor -> vault-novo (build, registry)" 1 "consumidor -> vault-novo (build): 'vault-*' fora da regra" \
    LOCKMESH_CORE_PATH="$c" -- --consumer --manifest-path "$base/c-prefix-reg/Cargo.toml"

# 22. LOCKMESH_CORE_PATH inválida => exit 2.
expect "LOCKMESH_CORE_PATH inexistente => exit 2" 2 "LOCKMESH_CORE_PATH não é um diretório existente" \
    LOCKMESH_CORE_PATH="$base/nao-existe" -- --consumer --manifest-path "$base/c-path-noenv/Cargo.toml"

# 23. LIMITAÇÃO CONHECIDA: git com URL exata + [patch."<url>"] para path externo
#     PASSA (o --no-deps não expõe [patch]). Se este caso começar a falhar, o
#     check-deps passou a ver o patch: converta em caso de detecção.
consumer_pkg "$base/c-git-patch" "$(printf '[dependencies]\nvault-engine = { git = "%s" }\n\n[patch."%s"]\nvault-engine = { path = "../core-outside/vault-engine" }' "$CORE_GIT_URL" "$CORE_GIT_URL")"
expect "LIMITAÇÃO CONHECIDA: git exato + [patch] para path externo não é detectado" 0 "check-deps (consumer): ok" \
    LOCKMESH_CORE_GIT="$CORE_GIT_URL" -- --consumer --manifest-path "$base/c-git-patch/Cargo.toml"

# 24. CDPATH: LOCKMESH_CORE_PATH relativa com um diretório-isca de mesmo nome
#     no CDPATH. Sem `unset CDPATH` no check-deps, o `cd` do canon() iria para
#     a isca (e imprimiria o caminho), e a dep por path no core real seria
#     reportada como fora do checkout (exit 1).
mkdir -p "$base/isca/core"
cd "$base"
expect "CDPATH não desvia LOCKMESH_CORE_PATH relativa" 0 "check-deps (consumer): ok" \
    LOCKMESH_CORE_PATH=core CDPATH="$base/isca" -- --consumer --manifest-path "$base/c-noenv/Cargo.toml"
cd "$ROOT"

# 25. Versão do bash: o mínimo só pode subir (BASH_VERSINFO é readonly e não
#     dá para simular bash antigo); fora do bash (sh/dash) falha com exit 2.
expect "bash abaixo do mínimo => exit 2" 2 "requer bash >= 99.0" \
    LOCKMESH_BASH_MIN_MAJOR=99 -- --manifest-path "$c/Cargo.toml"
expect "LOCKMESH_BASH_MIN_MAJOR menor não baixa o mínimo" 0 "check-deps (core): ok" \
    LOCKMESH_BASH_MIN_MAJOR=1 -- --manifest-path "$c/Cargo.toml"
expect "LOCKMESH_BASH_MIN_MAJOR inválida => exit 2" 2 "LOCKMESH_BASH_MIN_MAJOR inválida" \
    LOCKMESH_BASH_MIN_MAJOR=4.9 -- --manifest-path "$c/Cargo.toml"
expect_cmd "autoteste também exige bash >= 4.3" 2 "requer bash >= 99.0" \
    LOCKMESH_BASH_MIN_MAJOR=99 -- bash "$SELF"
if command -v sh >/dev/null 2>&1 && [[ -z "$(sh -c 'printf %s "${BASH_VERSION-}"')" ]]; then
    expect_cmd "rodar com sh (não bash) => exit 2" 2 "requer bash" -- sh "$CHECK" --manifest-path "$c/Cargo.toml"
else
    echo "pulado: 'sh' ausente ou é bash"
fi

# 26. Chave de array vinda do metadata não é avaliada: um `$(...)` no nome de
#     pacote/dependência não executa. O cargo real rejeita `$` em nomes, então
#     um `cargo` falso no PATH devolve o metadata forjado. BASH_COMPAT=51
#     restaura a reavaliação de subscritos das versões 4.3..5.1 (aceitas pelo
#     script), para o caso detectar regressão também num runner com bash novo.
inj="$WORK/injecao"
mkdir -p "$inj/bin" "$inj/ws"
printf '%s\n' '#!/bin/sh' 'cat "$FAKE_METADATA"' >"$inj/bin/cargo"
chmod +x "$inj/bin/cargo"
jq -n --arg ws "$inj/ws" --arg d "$inj" '{
    workspace_root: $ws,
    workspace_members: ["m1", "m2"],
    packages: [
        {id: "m1", name: "a$(touch \($d)/pwned1)", dependencies: [
            {name: "b$(touch \($d)/pwned2)", kind: null, target: null, source: null, path: $ws}]},
        {id: "m2", name: "vault-core", dependencies: [
            {name: "vault-$(touch \($d)/pwned3)", kind: null, target: null, source: null, path: $ws}]}
    ]}' >"$inj/metadata.json"
expect "\$(...) em nome do metadata não executa (core)" 1 "VIOLAÇÃO" \
    BASH_COMPAT=51 PATH="$inj/bin:$PATH" FAKE_METADATA="$inj/metadata.json" -- --manifest-path "$inj/ws/Cargo.toml"
expect "\$(...) em nome do metadata não executa (consumer)" 1 "'vault-*' fora da regra" \
    BASH_COMPAT=51 PATH="$inj/bin:$PATH" FAKE_METADATA="$inj/metadata.json" LOCKMESH_CORE_PATH="$inj/ws" -- --consumer --manifest-path "$inj/ws/Cargo.toml"
for m in pwned1 pwned2 pwned3; do
    if [[ -e "$inj/$m" ]]; then
        echo "FALHOU: chave de array executou comando (marcador $m criado)" >&2
        failures=$((failures + 1))
    else
        echo "ok: marcador $m não foi criado"
    fi
done

# 9. Erro de ferramenta retorna 2, não 1.
expect "manifest inexistente => exit 2" 2 "" -- --manifest-path "$WORK/nao-existe/Cargo.toml"

if [[ "$failures" -gt 0 ]]; then
    echo "check-deps-selftest: $failures caso(s) falharam" >&2
    exit 1
fi
echo "check-deps-selftest: todos os casos passaram"
