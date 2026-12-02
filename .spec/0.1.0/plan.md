# lockmesh-core 0.1.0 — Plano técnico

> **Como.** Requisitos em [spec.md](spec.md); tarefas em [tasks.md](tasks.md).

## 1. Estrutura do repositório

```text
lockmesh-core/
├─ Cargo.toml                  # [workspace], resolver 2, publish = false em todos os crates
├─ rust-toolchain.toml         # toolchain estável fixada
├─ deny.toml                   # cargo-deny: licenças, advisories, fontes
├─ crates/
│  ├─ vault-core/              # domínio puro: entidades, HLC, dots, vv, merge. SEM I/O, SEM async
│  ├─ vault-crypto/            # Argon2id, XChaCha20-Poly1305, HKDF, HMAC, key slots, zeroize
│  ├─ vault-format/            # CBOR determinístico, envelopes, header, meta, bundle ↔ packed
│  ├─ vault-sync/              # algoritmo pull/push, tombstones, GC, rebase, histórico
│  ├─ vault-store/             # port BlobStore + réplica local + estado de sync
│  ├─ vault-transport/         # adapters: pasta local/montada, WebDAV
│  ├─ vault-kdbx/              # import (keepass-rs) / export (XML próprio)
│  ├─ vault-engine/            # FACHADA: casos de uso, handles, eventos, erros
│  ├─ vault-tokens/            # tokens de design gerados para Rust
│  └─ vault-cli/               # binário de dev/QA/scripts
├─ design/
│  ├─ tokens.json              # DTCG, fonte única (tokens v0 aprovados)
│  ├─ gen/                     # gerador → crates/vault-tokens e design/dart
│  └─ dart/                    # pacote Dart lockmesh_tokens (consumido pelo app via git + path)
├─ spec/
│  ├─ format-v0.md             # formato do cofre (pública)
│  ├─ sync-v0.md               # protocolo de sync
│  ├─ threat-model.md
│  └─ vectors/                 # vetores de teste (JSON + binários)
├─ fuzz/                       # cargo-fuzz: envelope, CBOR, header, KDBX
├─ scripts/check-deps.(sh|rs)  # regra de dependência entre crates
└─ .github/workflows/          # CI
```

### Regra de dependência (checada no CI)

```text
vault-engine → vault-core, vault-sync, vault-store, vault-transport, vault-kdbx
vault-sync → vault-core, vault-format
vault-format → vault-crypto, vault-core
vault-kdbx → vault-core
vault-store → vault-format
vault-transport → vault-store
vault-cli → vault-engine
vault-tokens → (nenhum crate vault-*)
```
Consumidores externos (desktop, app/`vault-ffi`) só podem depender de `vault-engine` e `vault-tokens`.

## 2. Decisões técnicas e versões

| Tema | Escolha | Origem |
|---|---|---|
| KDF | `argon2` 0.5.x, Argon2id, m = 64 MiB, t calibrado ≥ 3 (~1 s), salt 32 B | ADR-005 |
| AEAD | `chacha20poly1305` 0.10.x (XChaCha20-Poly1305) | ADR-005 |
| Derivação/MAC | `hkdf`, `hmac`, `sha2` (últimas estáveis) | ADR-005 |
| Memória | `zeroize`, `secrecy`; `mlock` best-effort (atrás de feature por plataforma) | ADR-005 |
| Serialização | CBOR determinístico com chaves inteiras (crate a escolher na C-010: `ciborium` ou `minicbor`, critério = determinismo + preservação de desconhecidos) | Doc principal |
| KDBX leitura | `keepass` (keepass-rs), isolado em `vault-kdbx` | ADR-006 |
| KDBX escrita | camada XML própria; avaliar reaproveitar container/cripto do keepass-rs, `kdbx-rs`, `keepass-ng` | ADR-006 |
| WebDAV | cliente HTTP com `rustls` (sem OpenSSL), ETag + If-Match | ADR-004 |
| Async | `tokio` só em `vault-transport`, `vault-sync` (orquestração) e `vault-engine`; `vault-core` síncrono | Doc principal |
| IDs | UUID v4 (16 B), idênticos ao UUID do KDBX | ADR-003/006 |
| Tokens | DTCG; gerador próprio em Rust (ou Style Dictionary) produzindo `vault-tokens` e `design/dart` | ADR-010 |

⚠️ Versões exatas são fixadas no `Cargo.toml` na tarefa de esqueleto e qualquer atualização passa pela Segurança.

## 3. Componentes

### 3.1 `vault-crypto`
- `Kdf::derive(password, keyfile?, params) -> Kek` (Secret).
- `KeySlot { kind: Password | Recovery, wrapped_vk, params }` (slots do header); `wrap/unwrap` com AEAD. O slot biométrico **não** é um `KeySlot` do header: o app guarda localmente a VK embrulhada pelo Keystore/Secure Enclave e a devolve via `Unlock::RawKey`.
- `Subkeys::from_vk(vk)` via HKDF com rótulos fixos: `records`, `names`, `header-mac`.
- `seal(record_key, aad, plaintext) -> (nonce, ct)` / `open(...)`; padding por buckets (tabela fixa na spec).
- `calibrate(target_ms) -> Argon2Params`.

### 3.2 `vault-format`
- Envelope de registro: `version | kind | nonce | ciphertext` (layout exato em `spec/format-v0.md`).
- Header: magic `LMV0`, versão, `vault_id`, KDF params, slots, MAC.
- `meta.rec`: nome, config, `devices`, `gc_horizon`, **`checkpoint: reservado`** (campo opcional ignorado pela 0.1.0, preservado na escrita).
- `ItemKind::Passkey` aceito e preservado, sem UI/semântica.
- Bundle (diretório com sharding `items/<aa>/`) e packed (arquivo único tipo packfile: índice + registros).

### 3.3 `vault-core`
- Entidades `ItemRecord`, `GroupRecord`, `Field`, `Versioned<T>`, `Dot`, `Hlc`, `VersionVector`, `HistoryEntry`.
- `merge(a, b) -> (merged, conflicts)`: puro, comutativo, associativo, idempotente.
- HLC com limite de avanço configurável.

### 3.4 `vault-store`
- Port `BlobStore`: `list(prefix) -> [(path, etag)]`, `get(path)`, `put_if(path, bytes, expected_etag)`, `delete`, `probe() -> Header`.
- Réplica local (diretório interno do app) + estado de sync + fila *dirty*.

### 3.5 `vault-transport`
- `FolderStore`: escrita em temporário + `rename` atômico + releitura; detecção e fusão de cópias de conflito de terceiros; nunca deixa arquivos duplicados.
- `WebDavStore`: PROPFIND para listagem, GET, PUT com `If-Match`/`If-None-Match: *`, tratamento de 412; TLS via rustls.
- Credenciais recebidas do app (o core não acessa chaveiro do SO).

### 3.6 `vault-sync`
- Pull: listar → comparar com estado local → baixar alterados → merge.
- Push: registros não dominados pelo remoto → `put_if`; em 412, baixar, refazer merge e reenviar.
- Tombstones (edição vence), GC por `gc_horizon` (90 dias + todos os dispositivos viram), rebase de dispositivo atrasado preservando itens nunca enviados.
- Histórico por item (N configurável); perdedores de conflito nunca podados antes da revisão; transbordo para blob acima do limite.
- Sondagem paralela por perfil (timeouts LAN/nuvem), confere `vault_id`; modos `failover` e `espelho`.

### 3.7 `vault-kdbx`
- Import KDBX 3.1/4.x → registros, com mapeamento da spec e `ext["kdbx.*"]`.
- Export KDBX 4.x com writer XML próprio que reemite `ext["kdbx.*"]`.
- Baseline cifrado do último export para diff de 3 vias na reimportação.

### 3.8 `vault-engine` (API pública — rascunho)

```rust
pub struct Engine;                       // raiz; recebe adapters por injeção
pub struct VaultHandle(u64);             // opaco; vários abertos ao mesmo tempo

impl Engine {
    pub fn profiles(&self) -> Vec<Profile>;
    pub fn profile_upsert(&self, p: Profile) -> Result<ProfileId, VaultError>;
    pub async fn vault_create(&self, req: CreateVault) -> Result<(VaultHandle, RecoveryKey), VaultError>;
    pub async fn vault_open(&self, profile: ProfileId, unlock: Unlock) -> Result<VaultHandle, VaultError>;
    pub async fn vault_join(&self, profile: ProfileId, unlock: Unlock) -> Result<VaultHandle, VaultError>; // cofre existente no endpoint
    #[cfg(feature = "native-slot")]
    pub fn vault_key_for_local_slot(&self, h: VaultHandle) -> Result<SecretBytes, VaultError>;            // só para vault-native
    pub fn vault_lock(&self, h: VaultHandle);
    pub async fn change_password(&self, h: VaultHandle, new: Unlock) -> Result<(), VaultError>;
    pub fn items_query(&self, h: VaultHandle, q: Query) -> Result<Vec<ItemSummary>, VaultError>; // sem segredos
    pub fn item_get(&self, h: VaultHandle, id: ItemId) -> Result<ItemView, VaultError>;         // protegidos = placeholder
    pub fn field_reveal(&self, h: VaultHandle, id: ItemId, key: FieldKey) -> Result<SecretBytes, VaultError>;
    pub fn item_save(&self, h: VaultHandle, edit: ItemEdit) -> Result<ItemId, VaultError>;
    pub fn item_trash(&self, h: VaultHandle, id: ItemId) -> Result<(), VaultError>;
    pub fn item_restore(&self, h: VaultHandle, id: ItemId) -> Result<(), VaultError>;
    pub fn item_delete(&self, h: VaultHandle, id: ItemId) -> Result<(), VaultError>;
    pub fn conflicts(&self, h: VaultHandle) -> Result<Vec<Conflict>, VaultError>;
    pub fn conflict_resolve(&self, h: VaultHandle, r: Resolution) -> Result<(), VaultError>;
    pub async fn sync_now(&self, h: VaultHandle) -> Result<SyncReport, VaultError>;
    pub fn events(&self, h: VaultHandle) -> EventStream;     // SyncStatus, Locked, Conflict, ClockSkew…
    pub fn generate(&self, spec: GenSpec) -> SecretBytes;
    pub fn totp_now(&self, h: VaultHandle, id: ItemId) -> Result<Totp, VaultError>;
    pub async fn kdbx_import(&self, h: VaultHandle, src: FileRef, unlock: Unlock) -> Result<ImportReport, VaultError>;
    pub async fn kdbx_export(&self, h: VaultHandle, dst: FileRef, unlock: Unlock) -> Result<(), VaultError>;
}

#[non_exhaustive]
pub enum VaultError { WrongKey, Locked, Corrupt, Network, Conflict, NotFound, Unsupported, Io, Cancelled }
```
`Unlock = Password(Secret) | PasswordAndKeyFile(Secret, FileRef) | RecoveryKey(Secret) | RawKey(Secret)`. Credenciais de endpoint entram no `Profile` como valores recebidos do chaveiro do SO pelo app, nunca persistidos pelo core. `FileRef` aceita caminho ou descritor de arquivo (SAF no Android). O contrato final é fechado pelo Arquiteto na tarefa C-005 e congelado na tag `v0.1.0-alpha.1`.

## 4. Marcos e tags

| Marco | Conteúdo | Tag | Desbloqueia |
|---|---|---|---|
| M0 — F0 | esqueleto, CI, licença, specs, modelo de ameaças, tokens | `v0.1.0-alpha.0` | desktop e app começam esqueleto/tema |
| M1 — F1 | crypto, format, store local, engine, CLI, vetores, fuzz | `v0.1.0-alpha.1` | desktop F2 (cofre local), app MVP local |
| M2 — F3 | KDBX import/export | `v0.1.0-alpha.2` | telas de import/export |
| M3 — F4 | sync, transportes, failover, conflitos | `v0.1.0-alpha.3` | telas de endpoints/sync/conflitos |
| Release | gates de Segurança e Validador | `v0.1.0` | release dos apps |

Desktop e app fixam a tag (`tag = "v0.1.0-alpha.N"`) e usam `[patch]` local (ADR-010) durante o desenvolvimento.

## 5. Estratégia de testes

| Tipo | Onde | Ferramenta |
|---|---|---|
| Unitários | todos os crates | `cargo test` |
| Propriedade | merge (comutatividade, associatividade, idempotência), convergência com N réplicas e ordens aleatórias, GC/rebase | `proptest` |
| Vetores | KDF, AEAD (cruzado com libsodium), HKDF, envelope, header, CBOR | `spec/vectors/` |
| Fuzz | envelope, header, CBOR, packed, KDBX | `cargo-fuzz` (CI noturno + curto no PR) |
| Round-trip KDBX | arquivos reais do KeePassXC e KeePass 2 (sem segredos reais) | fixtures em `crates/vault-kdbx/tests/` |
| Integração de sync | pasta temporária; servidor WebDAV de teste em container | testes `#[ignore]` + job dedicado |
| Simulação | relógio adiantado, escrita perdida, 412, endpoint servindo estado antigo | testes de sync |
| Cobertura | todos os crates do workspace | `cargo-llvm-cov` (RNF-08, §5.1) |

### 5.1 Cobertura (RNF-08)

- **Ferramenta:** `cargo-llvm-cov` (instrumentação nativa do LLVM via componente `llvm-tools-preview` do rustup, sem dependência no grafo de crates). É **ferramenta nova de CI**: instalada com `cargo install --locked cargo-llvm-cov --version <fixa>` (mesma política de `cargo-audit`/`cargo-deny` no `ci.yml`), versão registrada em variável `CARGO_LLVM_COV_VERSION`, e o componente `llvm-tools-preview` entra em `rust-toolchain.toml`. Passa pela Segurança na tarefa de CI.
- **Total do workspace:** `cargo llvm-cov --workspace --all-features --locked --ignore-filename-regex '<exclusões>' --fail-under-lines 90`.
- **Por crate:** `--fail-under-lines` só olha o total, então o CI gera também `cargo llvm-cov report --json --summary-only` e um script (`scripts/check-coverage.sh`, só `bash` + `jq` do runner, ou um binário Rust sem dependências novas) agrupa os arquivos por crate (`crates/<nome>/` e `design/gen/`) e falha se algum crate ficar < 90% de linhas. Crate com **0 linhas instrumentáveis** (ex.: crates ainda vazios) é reportado como "n/a" e não falha; deixa de ser "n/a" assim que ganhar código.
- **Métrica:** linhas (`lines`). Regiões e funções são reportadas, mas não barram.
- **Testes contados:** unitários, de integração (`tests/`), de propriedade e doctests (`--doctests` quando estável na toolchain fixada; senão, só os demais, registrado no relatório). Testes `#[ignore]` (WebDAV em container) entram só no job noturno e não contam para o gate de PR.
- **Exclusões permitidas** (lista fechada; qualquer outra exige ADR):

  | Caminho | Justificativa |
  |---|---|
  | `crates/vault-tokens/src/generated.rs` | Código gerado por `design/gen` a partir de `tokens.json` (só constantes). A correção é garantida pelo `design/gen --check` no CI e pelos testes do gerador; a doc continua obrigatória (o gerador emite `///`). |
  | `design/dart/lib/lockmesh_tokens.dart` | Gerado pelo mesmo gerador (cabeçalho `@generated`); fora da medição Rust de qualquer forma, listado para deixar explícito que o pacote Dart de tokens não tem gate de cobertura próprio. |
  | `src/main.rs` de crates binários (`vault-cli`, `design/gen`) **somente se trivial** | "Trivial" = `fn main` que só lê argumentos/ambiente, chama uma função de biblioteca coberta por testes e converte o resultado em `ExitCode`, sem outra lógica. Toda a lógica fica em `lib.rs`/módulos, que contam para a cobertura. Excluído pelo nome do arquivo (`--ignore-filename-regex`); se `#[coverage(off)]` estiver estável na toolchain fixada, pode ser usado só em `fn main` (confirmar em C-00C). Hoje `design/gen/src/main.rs` **não** é trivial (`run` faz I/O e a lógica toda está no arquivo): C-00C extrai a lógica para `lib.rs`/módulos. |

  `tests/`, `benches/` e `fuzz/` não são código de produção. Como o `cargo-llvm-cov` trata módulos `#[cfg(test)]` embutidos em `src/` (se entram ou não na conta) é confirmado em C-00C e registrado aqui.

### 5.2 Documentação (RNF-08)

- **Estilo:** `//!` no topo de cada crate e módulo (propósito, invariantes, relação com a spec); `///` em cada item com uma frase de resumo e, quando aplicável:
  - `# Argumentos`: cada parâmetro não óbvio;
  - `# Retornos`: o que volta e em que unidades/formato;
  - `# Errors`: cada variante de erro possível e quando ocorre;
  - `# Panics`: quando pode entrar em pânico (na API pública a resposta esperada é "nunca", RS-08);
  - `# Segurança`: tratamento de segredos, tempo constante, zeroização, dado não confiável;
  - `# Safety`: só se um dia houver `unsafe` aprovado (RS-09).
  - Links para outros itens com intra-doc links (``[`Tipo`]``).
- ⚠️ **Títulos verificados pelo clippy:** `missing_errors_doc` e `missing_panics_doc` procuram os títulos literais `# Errors` e `# Panics` (em inglês). Por isso esses dois títulos ficam em inglês; os demais podem ficar em português. Confirmar empiricamente na tarefa C-00C e, se o usuário preferir tudo em português, decidir qual dos dois cede (ver §8).
- **Lints no workspace** (`[workspace.lints]` do `Cargo.toml`, herdados por todos os crates com `[lints] workspace = true`):
  ```toml
  [workspace.lints.rust]
  missing_docs = "deny"                         # hoje "warn"

  [workspace.lints.rustdoc]
  broken_intra_doc_links = "deny"
  private_intra_doc_links = "deny"

  [workspace.lints.clippy]
  missing_docs_in_private_items = "deny"
  missing_errors_doc = "deny"
  missing_panics_doc = "deny"
  ```
  O que muda de fato: hoje `missing_docs = "warn"` já quebra o CI porque o clippy roda com `-D warnings`, mas os três lints do clippy são novos (não fazem parte de `clippy::all`). Subi-los para `deny` **exige ajustar o código existente antes** (C-00C), senão o CI fica vermelho; por isso a ordem é C-00C → C-00B.
- **Alcance dos lints:** `missing_errors_doc`/`missing_panics_doc` só olham funções públicas; `missing_docs_in_private_items` cobre os privados. A **qualidade** e a **completude** das seções (ex.: listar todas as variantes de erro) não são checadas por máquina e ficam com o Validador.
- **Testes:** módulos `#[cfg(test)]` têm `//!` dizendo o que testam; funções de teste podem ficar sem `///` via `#[allow(clippy::missing_docs_in_private_items)]` **no módulo de teste** (nome do teste já descreve o caso). Helpers de teste não triviais têm `///`.
- **Código gerado:** `generated.rs` **não** é isento de doc: o gerador emite `///` para cada constante e módulo.
- **Referências (estilo Javadoc `@see`/`{@link}`):** usar intra-doc links; o lint `broken_intra_doc_links` garante que existem.
- **CI:** `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps --document-private-items --all-features --locked`.

## 6. CI (GitHub Actions)

- PR: `fmt`, `clippy -D warnings`, `test` (Linux/Windows/macOS), checagem de grafo de crates, `cargo audit`, `cargo deny`, fuzz curto, build cross para Android/iOS (check).
- PR (RNF-08): job `coverage` (Linux; total ≥ 90% + checagem por crate, §5.1) e job `docs` (`cargo doc` com `-D warnings`, §5.2). Os lints de doc rodam no job `clippy` existente.
- Noturno: fuzz longo, testes de integração WebDAV, propriedade com mais casos.
- Release: tag → artefatos de `vault-cli` e vetores anexados.

## 7. Riscos e mitigação

| Risco | Mitigação |
|---|---|
| Writer KDBX perder dados | XML próprio + round-trip byte a byte do XML lógico + fuzz |
| Escrita perdida em pasta sem CAS | releitura pós-rename; próximo sync reenvia (eventual correção) |
| Muitos arquivos pequenos no WebDAV | listagem por PROPFIND Depth 1 por shard; cache de ETags |
| Relógio adiantado | limite no HLC + evento `ClockSkew` |
| Divergência de versão entre apps | uma tag do core = spec + crates + tokens (ADR-010) |
| XChaCha sem spec final | vetores cruzados com libsodium |

## 8. Decisões pendentes que afetam esta versão

| Pendência | Bloqueia | Tarefa |
|---|---|---|
| Licença (ADR-009) | M0 | C-002 |
| `p` do Argon2id (o crate paraleliza lanes?) | M1 | C-021 |
| Auditoria NCC cobriu XChaCha? | M1 (informativo) | C-021 |
| Crate CBOR | M1 | C-010 |
| Estratégia do writer KDBX (reaproveitar keepass-rs, kdbx-rs, keepass-ng ou próprio) | M2 | C-040 |
| Títulos de seção em inglês (`# Errors`/`# Panics`, exigidos pelo clippy) vs. tudo em português | M0 | C-00C / usuário |
