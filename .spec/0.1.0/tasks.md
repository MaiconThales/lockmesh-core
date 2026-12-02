# lockmesh-core 0.1.0 — Tarefas

> Requisitos em [spec.md](spec.md); desenho em [plan.md](plan.md).
> Executadas via `/orquestrador`. **Validador** revisa toda tarefa; **Seg** = passa também pela Segurança. `[P]` = pode rodar em paralelo com as outras `[P]` do mesmo marco.
> Formato: `- [ ] ID · descrição — agente · depende de · gate`. Marque `[x]` só depois do parecer APROVADO.
>
> **Definição de pronto (RNF-08, vale para toda tarefa com código, em qualquer gate):** a tarefa só recebe **APROVADO** se, no escopo tocado, (1) cada crate alterado tem cobertura de linhas **≥ 90%** (e o total do workspace continua ≥ 90%), com exclusões apenas as de plan.md §5.1; e (2) todo item público e privado relevante criado ou alterado tem doc no estilo Javadoc (plan.md §5.2), com lints de doc e `cargo doc -D warnings` verdes. Antes de C-00B existir no CI, a tarefa anexa ao relatório a saída de `cargo llvm-cov` e de `cargo clippy`/`cargo doc` rodados localmente. Tarefas só de documento (specs, ADRs) não têm gate de cobertura. Os testes que levam aos 90% entram **na própria tarefa de implementação**; as tarefas de teste já previstas (C-022, C-032, C-037, C-043, C-044, C-051, C-058) são complementares (propriedade, fuzz, vetores, integração). **Transição:** o código anterior à regra (C-001 e o que já existe de C-009 em `vault-tokens` e `design/gen`) é regularizado em C-00C; C-009 pode ser aprovada com base nos critérios dela, ficando o RNF-08 desses arquivos a cargo de C-00C.

## M0 — Fundação (F0) → tag `v0.1.0-alpha.0`

- [x] C-001 · Esqueleto do workspace: `Cargo.toml` (resolver 2, `publish = false`), crates vazios, `rust-toolchain.toml`, `.gitignore`, README — `rust-core` · — · Validador
- [x] C-002 · Fechar a ADR-009 com o usuário e trocar o `LICENSE` (core e, em conjunto, desktop e app) — `arquiteto` + usuário · — · usuário
- [x] C-003 [P] · CI: fmt, clippy, test (3 SOs), `cargo audit`, `cargo deny` (`deny.toml`), build check Android/iOS — `rust-core` · C-001 · Seg
- [x] C-004 [P] · Script da regra de dependência entre crates (sobre `cargo metadata`) no CI — `rust-core` · C-001 · Validador
- [x] C-005 · Contrato da API do `vault-engine`: tipos, erros, eventos, `Unlock` (incl. `RecoveryKey` e `RawKey`), `FileRef`, grupos, anexos, perfis/credenciais de endpoint, `vault_join` e a API restrita `native-slot` — `arquiteto` · C-001 · Seg
- [x] C-006 [P] · `spec/format-v0.md`: header, slots, envelope, AAD, padding, CBOR, bundle/packed, `meta.rec`, **`ItemKind::Passkey` e campo de checkpoint reservados** — `arquiteto` · — · Seg
- [x] C-007 [P] · `spec/sync-v0.md`: HLC, dots, vv, merge, conflitos, tombstones, GC/rebase, protocolo pull/push, sondagem — `arquiteto` · — · Seg
- [x] C-008 [P] · `spec/threat-model.md` a partir da tabela de ameaças do vault (redação pelo Arquiteto, conteúdo validado pela Segurança) — `arquiteto` · — · **Seg**
- [x] C-009 [P] · `design/tokens.json` (DTCG) transcrevendo os tokens v0 aprovados + gerador → `vault-tokens` e `design/dart` (pacote `lockmesh_tokens`) — `design` · C-001 · Validador
- [x] C-00C · Aplicar RNF-08 ao código já existente: `vault-tokens` (doc de crate/módulos, `generated.rs` com `///` emitido pelo gerador, testes) e `design/gen` (separar lógica em `lib.rs`/módulos com `main.rs` trivial, `///`/`//!` em todos os itens incluindo privados, testes até ≥ 90% de linhas). Crates ainda vazios ganham só o `//!` de crate. Confirmar na prática quais títulos de seção o clippy aceita (`# Errors`/`# Panics`) e reportar — `rust-core` + `testador-rust` · C-001, C-009 · Validador
- [x] C-00B · CI de cobertura e docs (RNF-08): `cargo-llvm-cov` em versão fixa (`--locked`) + `llvm-tools-preview` no `rust-toolchain.toml`; job `coverage` com `--fail-under-lines 90` no total e script por crate; job `docs` (`cargo doc -D warnings`); lints `missing_docs`, `clippy::missing_docs_in_private_items`, `missing_errors_doc`, `missing_panics_doc` em `deny` no workspace — `rust-core` · C-003, C-00C · Seg
- [ ] C-00A · Tag `v0.1.0-alpha.0` — orquestrador (com OK do usuário) · C-001…C-009, C-00B, C-00C · Validador

## M1 — Core (F1) → tag `v0.1.0-alpha.1`

- [ ] C-010 · Escolher crate CBOR (determinismo + preservação de campos desconhecidos) e registrar — `arquiteto` · C-006 · Seg
- [ ] C-020 · `vault-crypto`: Argon2id, KEK, key slots do header (senha + key file opcional, recovery), HKDF, AEAD, padding, zeroize — `rust-core` · C-006 · **Seg**
- [ ] C-021 · Verificar se `argon2` paraleliza lanes (define `p`) e o escopo da auditoria NCC sobre XChaCha; implementar `calibrate()` — `seguranca` + `rust-core` · C-020 · **Seg**
- [ ] C-022 [P] · Vetores de teste de cripto cruzados com libsodium em `spec/vectors/` — `testador-rust` · C-020 · **Seg**
- [ ] C-030 · `vault-core`: entidades, `Versioned`, HLC (com limite), dots, `VersionVector`, histórico — `rust-core` · C-007 · Seg
- [ ] C-031 · `vault-format`: envelope, header + MAC, `meta.rec`, CBOR, bundle e packed + conversão — `rust-core` · C-010, C-020, C-030 · **Seg**
- [ ] C-032 [P] · Fuzz: envelope, header, CBOR, packed — `testador-rust` · C-031 · **Seg**
- [ ] C-033 · `vault-store`: port `BlobStore`, réplica local, estado de sync, fila dirty — `rust-core` · C-031 · Seg
- [ ] C-034 · `vault-engine` (local): criar/abrir/bloquear, vários handles, trocar senha, recovery, CRUD de itens e grupos, lixeira, anexos, busca sem segredos, `field_reveal`, eventos — `rust-core` · C-005, C-033 · **Seg**
- [ ] C-035 [P] · Gerador de senha/frase (entropia) e TOTP (RFC 6238) — `rust-core` · C-034 · Seg
- [ ] C-038 · Desbloqueio por recovery key e `Unlock::RawKey`; API restrita `vault_key_for_local_slot` atrás da feature `native-slot` (nunca exposta à ponte Dart) — `rust-core` · C-034 · **Seg**
- [ ] C-036 [P] · `vault-cli` (criar, abrir, listar, editar, gerar, totp) — `rust-adapters` · C-034 · Validador
- [ ] C-037 [P] · Testes: unidade + propriedade do modelo; teste "segredo nunca aparece em Debug/log/erro" — `testador-rust` · C-034 · Validador
- [ ] C-03A · Tag `v0.1.0-alpha.1` — orquestrador · M1 · Validador

## M2 — KDBX (F3) → tag `v0.1.0-alpha.2`

- [ ] C-040 · Decidir a estratégia do writer KDBX (reaproveitar keepass-rs, `kdbx-rs`, `keepass-ng` ou próprio) — `rust-adapters` + `seguranca` · C-03A · **Seg**
- [ ] C-041 · Import KDBX 3.1/4.x via `keepass` com mapeamento e `ext["kdbx.*"]`, relatório de import — `rust-adapters` · C-040 · **Seg**
- [ ] C-042 · Export KDBX 4.x com writer XML próprio + baseline cifrado para diff de 3 vias — `rust-adapters` · C-041 · **Seg**
- [ ] C-043 [P] · Round-trip contra arquivos do KeePassXC e KeePass 2 (CustomData, AutoType, ícones, TOTP, histórico, lixeira) — `testador-rust` · C-042 · Validador
- [ ] C-044 [P] · Fuzz do parser/writer KDBX — `testador-rust` · C-042 · **Seg**
- [ ] C-045 · `kdbx_import`/`kdbx_export` no `vault-engine` e no `vault-cli` — `rust-adapters` · C-042 · Seg
- [ ] C-04A · Tag `v0.1.0-alpha.2` — orquestrador · M2 · Validador

## M3 — Sync (F4) → tag `v0.1.0-alpha.3`

- [ ] C-050 · Merge por campo, detecção de conflito por dots, tombstones (edição vence), histórico com perdedores — `rust-core` · C-03A · **Seg**
- [ ] C-051 · Propriedade: comutatividade, associatividade, idempotência e **convergência com N réplicas em ordens aleatórias** — `testador-rust` · C-050 · Validador
- [ ] C-052 · `vault-sync`: pull/push incremental, `put_if`, tratamento de 412, reenvio — `rust-core` · C-050 · **Seg**
- [ ] C-053 · GC de tombstones por `gc_horizon` + rebase de dispositivo atrasado (preserva itens nunca enviados) — `rust-core` · C-052 · **Seg**
- [ ] C-054 [P] · `FolderStore`: rename atômico + releitura; detectar, fundir e apagar cópias de conflito de terceiros — `rust-adapters` · C-033 · **Seg**
- [ ] C-055 [P] · `WebDavStore`: PROPFIND, GET, PUT com If-Match, rustls, sem desligar verificação de certificado — `rust-adapters` · C-033 · **Seg**
- [ ] C-056 · Perfis, sondagem paralela (LAN/nuvem), conferência de `vault_id`, modos failover/espelho, offline — `rust-core` · C-052, C-054, C-055 · Seg
- [ ] C-059 · `vault_join`: conectar a cofre existente no endpoint (sondagem, conferir header, baixar para réplica local nova, registrar dispositivo) + comando no CLI — `rust-core` · C-056 · **Seg**
- [ ] C-057 · Conflitos e sync no `vault-engine` (`sync_now`, `conflicts`, `conflict_resolve`, eventos `SyncStatus`/`ClockSkew`) e no CLI — `rust-core` · C-056 · Seg
- [ ] C-058 [P] · Testes de integração: pasta temporária e WebDAV em container; simulação de relógio, escrita perdida, 412, endpoint com estado antigo — `testador-rust` · C-057 · Validador
- [ ] C-05A · Tag `v0.1.0-alpha.3` — orquestrador · M3 · Validador

## Release 0.1.0

- [ ] C-090 · Revisão de segurança completa da versão (crypto, format, sync, kdbx, transportes) — `seguranca` · M3 · **Seg**
- [ ] C-091 · Revisão final contra spec.md e critérios de pronto — `validador` · C-090 · Validador
- [ ] C-092 · README, CHANGELOG, atualização do vault (Roadmap F0/F1/F3/F4) — `documentador` · C-091 · Validador
- [ ] C-093 · Tag `v0.1.0` (com OK do usuário) — orquestrador · C-092 · usuário
