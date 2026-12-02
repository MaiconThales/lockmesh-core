# lockmesh-core

Núcleo em Rust do **Lockmesh**, gerenciador de senhas com cofre cifrado e
sincronização entre dispositivos por endpoints tratados como não confiáveis
(na 0.1.0: pasta local/montada e WebDAV); nenhum endpoint vê conteúdo em
claro. Este repositório concentra o domínio, a criptografia, o formato do
cofre, a sincronização, os transportes, a compatibilidade KDBX e a fachada
`vault-engine` consumida pelo desktop (`lockmesh-desktop`) e pelo app
(`lockmesh-app`, via `vault-ffi`).

> Estado: esqueleto (versão 0.1.0, marco M0). Os crates ainda não têm
> implementação.

## Estrutura

```text
lockmesh-core/
├─ Cargo.toml            # workspace (resolver 2, publish = false)
├─ rust-toolchain.toml   # toolchain estável fixada
├─ crates/
│  ├─ vault-core/        # domínio puro: entidades, HLC, dots, vv, merge (sem I/O, sem async)
│  ├─ vault-crypto/      # Argon2id, XChaCha20-Poly1305, HKDF, HMAC, key slots, zeroize
│  ├─ vault-format/      # CBOR determinístico, envelopes, header, meta, bundle <-> packed
│  ├─ vault-sync/        # pull/push, tombstones, GC, rebase, histórico
│  ├─ vault-store/       # port BlobStore + réplica local + estado de sync
│  ├─ vault-transport/   # adapters: pasta local/montada, WebDAV
│  ├─ vault-kdbx/        # import/export KDBX
│  ├─ vault-engine/      # FACHADA: casos de uso, handles, eventos, erros
│  ├─ vault-tokens/      # tokens de design gerados para Rust
│  └─ vault-cli/         # binário de dev/QA/scripts
├─ design/               # tokens de design (DTCG) e geradores
├─ spec/                 # especificações públicas e vetores de teste
├─ fuzz/                 # alvos cargo-fuzz
└─ scripts/              # scripts auxiliares (ex.: checagem do grafo de crates)
```

## Regra de dependência entre crates

```text
vault-engine    → vault-core, vault-sync, vault-store, vault-transport, vault-kdbx
vault-sync      → vault-core, vault-format
vault-format    → vault-crypto, vault-core
vault-kdbx      → vault-core
vault-store     → vault-format
vault-transport → vault-store
vault-cli       → vault-engine
vault-tokens    → (nenhum crate vault-*)
vault-core, vault-crypto → (nenhum crate vault-*)
```

Consumidores externos (desktop e app/`vault-ffi`) só podem depender de
`vault-engine` e `vault-tokens`. A regra será verificada automaticamente no CI.

## Como compilar

Requer `rustup`; a toolchain é selecionada por `rust-toolchain.toml`.

```sh
cargo build --workspace
cargo test --workspace
cargo fmt --all --check
cargo clippy --workspace --all-targets -- -D warnings
```

## Políticas

- `unsafe` é proibido em todo o workspace (`unsafe_code = "forbid"`).
- Nenhum crate é publicado no crates.io (`publish = false`); os apps consomem
  o core por dependência git fixada em tag.

## Licença

Conforme a ADR-009:

- **Crates do core:** MIT **ou** Apache-2.0, à sua escolha
  ([`LICENSE-MIT`](LICENSE-MIT), [`LICENSE-APACHE`](LICENSE-APACHE)).
- **Spec do formato, do sync, modelo de ameaças e vetores (`spec/`):**
  CC-BY-4.0 ([`spec/LICENSE`](spec/LICENSE)).
- Os apps (`lockmesh-desktop`, `lockmesh-app`) são GPL-3.0.
