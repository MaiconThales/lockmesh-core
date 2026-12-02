# lockmesh-core 0.1.0 — Especificação

> **O quê e por quê.** O *como* está em [plan.md](plan.md); as tarefas, em [tasks.md](tasks.md).
> Fonte: vault `Lockmesh/` (documento principal + ADR-001 a ADR-010). Em caso de divergência, a ADR aceita vence e este arquivo deve ser corrigido.

| Campo | Valor |
|---|---|
| Versão | 0.1.0 |
| Status | aprovado em 2026-12-01 (premissas confirmadas pelo usuário) |
| Fases do roadmap | F0 Fundação · F1 Core · F3 KDBX · F4 Sync |
| Consumidores | `lockmesh-desktop` 0.1.0 e `lockmesh-app` 0.1.0 (dependência git por tag, ADR-010) |
| Criado em | 2026-12-01 |

---

## 1. Contexto

O Lockmesh é um gerenciador de senhas **local-first** e **zero-knowledge**. O `lockmesh-core` é o núcleo em Rust compartilhado pelo desktop (Iced) e pelo app (Flutter): criptografia, formato do cofre, merge, sincronização, KDBX e a fachada `vault-engine`, única API que as UIs enxergam.

## 2. Objetivo da 0.1.0

Entregar um núcleo que permita aos dois apps:
1. criar, abrir, editar e bloquear cofres locais cifrados (vários ao mesmo tempo);
2. importar e exportar `.kdbx`;
3. sincronizar incrementalmente, por item e por campo, entre dispositivos através de **pasta local/montada** e **WebDAV**, com failover, modo offline e resolução de conflitos sem perda de dados;

acompanhado de uma **spec pública do formato** com vetores de teste, um **modelo de ameaças** e os **tokens de design v0**.

## 3. Escopo

### Dentro
- Workspace Cargo com os crates `vault-*` (ver plan.md), CI, licença.
- Spec `spec/format-v0.md`, `spec/sync-v0.md`, `spec/threat-model.md` e vetores de teste.
- Criptografia (ADR-005), formato e layout bundle + packed (ADR-004), modelo de dados (ADR-003).
- Réplica local, vários cofres abertos com handles independentes.
- `vault-engine` (fachada) e `vault-cli`.
- Gerador de senhas e frases-senha; TOTP.
- KDBX: importar e exportar (ADR-006).
- Sync: HLC, version vectors, merge por campo, tombstones, GC, histórico, conflitos; transportes **pasta** e **WebDAV**; sondagem e failover; detecção de cópias de conflito de terceiros.
- Tokens de design v0 (`design/tokens.json`) e geradores para Rust (`vault-tokens`) e Dart (`lockmesh_tokens`).
- **Reservas no formato** (sem implementação): `ItemKind::Passkey` e o campo do checkpoint anti-rollback em `meta.rec`.

### Fora (versões futuras)
- S3, SFTP e servidor próprio (v2/v3).
- KDBX "abrir direto" (experimental, depois da F3).
- Checkpoint anti-rollback assinado (F7).
- Passkeys (implementação), autofill e a ponte FFI (`vault-ffi` vive no `lockmesh-app`, ADR-010).
- Compartilhamento entre pessoas (**fora do produto**).
- Integração com navegador.
- Publicação no crates.io (`publish = false`).

## 4. Atores

| Ator | Interesse |
|---|---|
| Pessoa usuária | Guardar segredos com segurança e tê-los em todos os seus dispositivos, mesmo offline |
| App desktop / app mobile | Consumir uma API estável (`vault-engine`) sem conhecer cripto, formato ou transporte |
| Endpoint de armazenamento (pasta, NAS, WebDAV) | **Não confiável**: guarda blobs cifrados, pode falhar, atrasar ou servir dados antigos |
| Implementações de terceiros | Ler/gravar o formato a partir da spec e dos vetores |

## 5. Histórias e critérios de aceitação

**H1 — Criar cofre.** Como usuária, quero criar um cofre com senha mestra (e key file opcional) para guardar segredos.
- Dado nome, senha e destino, quando crio o cofre, então existem `header` e `meta.rec` válidos, a Vault Key é aleatória (256 bits) e embrulhada pelo slot de senha, e uma **recovery key** é gerada e exibida uma única vez.
- O Argon2id é calibrado no dispositivo (m = 64 MiB, t ≥ 3, alvo ~1 s, p conforme verificação da tarefa de calibração).

**H2 — Abrir e bloquear.** Quero desbloquear com senha, key file ou chave bruta (slot biométrico) e bloquear a qualquer momento.
- Senha errada retorna `VaultError::WrongKey` sem distinguir qual fator falhou.
- Ao bloquear, todo material de chave e todo segredo decifrado do handle são zerados.
- Vários cofres podem estar abertos; bloquear um não afeta os outros.

**H3 — Trocar senha / recovery.** Trocar a senha reescreve só o slot (sem recifrar registros). A recovery key desbloqueia o cofre e permite definir nova senha.

**H4 — Itens.** Quero criar, ler, editar, mover, favoritar, marcar tags, mandar para a lixeira, restaurar e excluir definitivamente itens dos tipos: Login, Nota segura, Cartão, Identidade, Chave SSH (e `custom:*`). `Passkey` existe só como tipo reservado.
- Listas e buscas retornam **resumos sem segredos**; segredos saem sob demanda, campo a campo.
- Cada edição gera nova entrada de histórico (últimas *N*, configurável).

**H5 — Anexos.** Anexos viram blobs imutáveis endereçados por `HMAC(kname, conteúdo)`, com deduplicação.

**H6 — Gerador e TOTP.** Gerar senha (tamanho 8–64, como no mockup aprovado, conjuntos A–Z, a–z, 0–9, símbolos, evitar ambíguos) e frase-senha, com estimativa de entropia; calcular TOTP (RFC 6238) de itens com `otp`.

**H7 — Importar KDBX.** Quero importar um `.kdbx` (KDBX 3.1 e 4.x) para um cofre Lockmesh.
- UUIDs viram IDs sem conversão; campos não mapeados vão para `ext["kdbx.*"]`.
- Um relatório informa itens importados, ignorados e avisos.

**H8 — Exportar KDBX.** Quero exportar um snapshot KDBX 4.x legível pelo KeePassXC e pelo KeePass 2.
- O export **nunca** é fonte de sync; guarda um *baseline* para reimportação com diff de 3 vias.
- Round-trip import → export preserva o XML lógico, incluindo CustomData, AutoType, ícones e TOTP.

**H9 — Sync.** Quero que minhas edições cheguem aos outros dispositivos por pasta compartilhada ou WebDAV, sem duplicar arquivos e sem sobrescrever o cofre inteiro.
- Só registros alterados são enviados e baixados.
- Escrita condicional (If-Match) no WebDAV; rename atômico + releitura na pasta.
- Duas réplicas que viram o mesmo conjunto de mudanças convergem para o mesmo estado, em qualquer ordem.

**H10 — Conflitos.** Quando dois dispositivos editam o mesmo campo sem terem visto a edição um do outro, quero ver o conflito e escolher.
- O perdedor vai para o histórico com a marca `conflict` e o item recebe o selo "revisar conflito"; nada é perdido.
- Sobrescrita sequencial **não** é conflito.
- Edição vence exclusão concorrente.

**H11 — Offline e failover.** Quero trabalhar offline e que o sync use o endpoint disponível.
- Edições offline ficam *dirty* na réplica local e sobem quando um endpoint voltar.
- Sondagem paralela (LAN ~300 ms, nuvem ~2 s), conferindo `vault_id`; modos `failover` e `espelho`.

**H12 — Pastas sincronizadas por terceiros.** Se Syncthing/Dropbox criarem cópias de conflito (`*.sync-conflict*`, "conflicted copy"), quero que o Lockmesh as funda no registro canônico e as apague.

**H14 — Conectar a um cofre existente.** Num dispositivo novo, quero apontar para um endpoint (pasta ou WebDAV) que já tem um cofre e começar a usá-lo.
- A sondagem confere o `header`; com a senha (ou recovery key), o core baixa os registros para uma réplica local nova e registra o dispositivo em `meta.rec`.

**H15 — Suporte ao slot biométrico local.** O app precisa criar e usar um slot biométrico **local**.
- Com o cofre aberto, o core entrega uma cópia da Vault Key **apenas** à ponte nativa Rust do app (`vault-native`), por uma API restrita (feature de compilação), para ser embrulhada pelo Keystore/Secure Enclave.
- `Unlock::RawKey` abre o cofre a partir dessa cópia. O slot nunca é gravado no header nem sincronizado.

**H13 — CLI.** Como desenvolvedora/QA, quero um `vault-cli` para criar, abrir, listar, editar, importar/exportar e sincronizar cofres, útil para testes e scripts.

## 6. Requisitos funcionais

| ID | Requisito |
|---|---|
| RF-01 | Header com magic, versão do formato, `vault_id`, parâmetros KDF, key slots e MAC (chave derivada por HKDF) |
| RF-02 | Key slots **no header**: senha (+ key file opcional) e recovery key. Caminhos de desbloqueio (`Unlock`): senha, senha + key file, recovery key e chave bruta (`RawKey`, usada pelo slot biométrico, que é **só local** e **nunca** vai para o header — ADR-005) |
| RF-03 | Registros serializados em **CBOR determinístico com chaves inteiras**, preservando campos desconhecidos |
| RF-04 | Layout **bundle** (`header`, `meta.rec`, `groups/`, `items/<aa>/`, `blobs/`) e **packed** com os mesmos registros; conversão nos dois sentidos |
| RF-05 | Modelo `ItemRecord`/`GroupRecord` com `Versioned<T>` (HLC + dot), `vv`, `history`, `trashed`, `tombstone`, `ext` |
| RF-06 | `ItemKind` fixo: Login, Nota, Cartão, Identidade, ChaveSSH, **Passkey (reservado)**; campos `custom:*` com flag `protected` |
| RF-07 | `meta.rec` com nome, config, registro de dispositivos, `gc_horizon` e **campo reservado do checkpoint anti-rollback** |
| RF-08 | Réplica local por cofre com estado de sync (`caminho → etag`) e marcação *dirty* |
| RF-09 | `vault-engine` com handles independentes por cofre, eventos (SyncStatus, Locked, Conflict…) e erros em enum fechado `VaultError` |
| RF-10 | Gerador de senha/frase e TOTP |
| RF-11 | Import KDBX 3.1/4.x via `keepass` (leitura); export KDBX 4.x via camada XML própria |
| RF-12 | Merge por campo (HLC), `vv` máximo ponto a ponto, detecção de conflito por dots, tombstones com "edição vence", GC por `gc_horizon` com rebase |
| RF-13 | Transportes: pasta local/montada e WebDAV, atrás de um port `BlobStore` |
| RF-14 | Perfis de cofre (no dispositivo) com lista de endpoints, escopo, prioridade e modo; sondagem e failover |
| RF-15 | Credenciais de endpoint **nunca** gravadas no cofre nem em texto plano: o core recebe-as do app (chaveiro do SO) |
| RF-16 | Tokens de design v0 em `design/tokens.json` (DTCG) + geração de `vault-tokens` (Rust) e `lockmesh_tokens` (Dart) |
| RF-17 | `vault-cli` cobrindo H1–H14 |
| RF-18 | Conectar a cofre existente num endpoint (`vault_join`) criando réplica local e registro de dispositivo |
| RF-19 | API restrita (feature `native-slot`) para exportar a VK ao `vault-native` do app; nunca exposta pela ponte Dart |

## 7. Requisitos de segurança

| ID | Requisito |
|---|---|
| RS-01 | Argon2id → KEK; VK aleatória 256 bits; HKDF para subchaves de registros, nomes/blobs e MAC do header |
| RS-02 | XChaCha20-Poly1305 com nonce aleatório de 192 bits; **nunca** reutilizar nonce |
| RS-03 | AAD = `vault_id ‖ record_id ‖ versão ‖ tipo`: impede trocar ou copiar registros entre cofres/posições |
| RS-04 | Padding do texto plano por buckets de tamanho |
| RS-05 | Nomes de arquivo = ID aleatório; anexos por HMAC; nada de conteúdo em claro no endpoint |
| RS-06 | Segredos em `zeroize`/`secrecy`; `mlock` em melhor esforço; comparações de MAC em tempo constante |
| RS-07 | Nenhum segredo em log, `Debug`, `Display`, mensagem de erro ou evento |
| RS-08 | Todo dado do endpoint, de `.kdbx` e de CBOR é **não confiável**: limites de tamanho, profundidade e contagem; sem `unwrap` em dado externo; sem pânico atravessando a API |
| RS-09 | `unsafe` proibido por padrão (`#![forbid(unsafe_code)]` onde possível); exceções documentadas e aprovadas pela Segurança |
| RS-10 | TLS obrigatório no WebDAV remoto; sem desabilitar verificação de certificado |
| RS-11 | Um dispositivo nunca regride para um estado mais antigo do que já viu (proteção de rollback local) |
| RS-12 | Proteção contra relógio adiantado no HLC (limite configurável + aviso) |
| RS-13 | Dependências passam por `cargo audit` e `cargo deny` no CI; dependência nova exige justificativa |
| RS-14 | Vetores de XChaCha20-Poly1305 **cruzados com libsodium** |

## 8. Requisitos não funcionais

| ID | Requisito |
|---|---|
| RNF-01 | `vault-core` puro: sem I/O e sem async |
| RNF-02 | Regra de dependência entre crates verificada no CI (script sobre `cargo metadata`) |
| RNF-03 | Desbloqueio ~1 s no dispositivo mais fraco suportado (calibração do Argon2id) |
| RNF-04 | Sync incremental: custo proporcional ao número de registros alterados, não ao tamanho do cofre |
| RNF-05 | Plataformas-alvo de compilação: Linux, Windows, macOS, Android (aarch64, armv7, x86_64), iOS (aarch64 + simulador) |
| RNF-06 | `cargo fmt`, `cargo clippy -D warnings` e testes verdes no CI |
| RNF-07 | Determinismo: mesma entrada → mesmos bytes de CBOR e mesmo estado de merge |
| RNF-08 | **Cobertura e documentação (regra transversal, vale para os 3 repos).** (a) Cobertura de **linhas** ≥ **90%** medida por `cargo llvm-cov` no CI, **no total do workspace e em cada crate** isoladamente (crate sem linhas instrumentáveis = "não se aplica", mas aparece no relatório); exclusões só as listadas em plan.md §5.1, com justificativa. (b) Todo item público **e** privado relevante (módulo, struct, enum, variante, trait, função, método, constante, campo) tem doc no estilo Javadoc: `//!` no módulo/crate e `///` no item, com resumo e, quando aplicável, as seções de argumentos, retornos, erros, panics e segurança (ver plan.md §5.2). **Verificação automática:** `missing_docs` e `clippy::missing_docs_in_private_items`, `missing_errors_doc`, `missing_panics_doc` em `deny`, `cargo doc` sem warnings e o job de cobertura falham o CI. **Verificação manual (Validador):** relevância e completude das seções, que os lints não checam |

## 9. Critérios de pronto da 0.1.0

- [ ] F0: workspace, CI (fmt, clippy, test, audit, deny, checagem do grafo de crates), licença definida (ADR-009), specs e modelo de ameaças publicados, tokens v0 gerando Rust e Dart.
- [ ] F0 (RNF-08): CI com gate de cobertura (≥ 90% no total e por crate) e de documentação (lints em `deny` + `cargo doc` sem warnings), e o código já existente (`vault-tokens`, `design/gen`) adequado à regra.
- [ ] Todas as fases: RNF-08 cumprido em cada tarefa entregue (ver "Definição de pronto" em tasks.md).
- [ ] F1: vetores de teste publicados e cruzados com libsodium; fuzz dos parsers (envelope, CBOR) rodando no CI; CLI cria/abre/edita cofres.
- [ ] F3: round-trip sem perda contra arquivos reais do KeePassXC e do KeePass 2.
- [ ] F4: teste de propriedade de **convergência com N réplicas e ordens aleatórias** verde; sync por pasta e WebDAV funcionando com failover; cópias de conflito de terceiros tratadas.
- [ ] Parecer **APROVADO** da Segurança para crypto, format, sync, kdbx e transportes, e do Validador para a versão.
- [ ] Tag `v0.1.0` publicada e consumida pelo desktop e pelo app.

## 10. Referências

- `Lockmesh/00 - Documento Principal.md`: Formato do cofre, Sincronização e conflitos, Compatibilidade KDBX, Estrutura do repositório, Design system.
- ADR-003 (sync), ADR-004 (layout e transportes), ADR-005 (cripto), ADR-006 (KDBX), ADR-007 (fronteira), ADR-009 (licença, em aberto), ADR-010 (repositórios).
- Mockup e tokens v0 aprovados: https://claude.ai/artifact/1xmeqykLViresvoNAcaScV
