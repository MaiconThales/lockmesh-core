# Contrato da API do `vault-engine` — v0

| Campo | Valor |
|---|---|
| Versão do contrato | v0 (lockmesh-core 0.1.0) |
| Status | rascunho para revisão (tarefa C-005; gate: Segurança) |
| Congelamento | na tag `v0.1.0-alpha.1` (plan.md §3.8). Antes disso, mudanças só por revisão deste arquivo |
| Fontes | `.spec/0.1.0/spec.md`, `.spec/0.1.0/plan.md` §3.8, documento principal do vault, ADR-002, ADR-003, ADR-004, ADR-005, ADR-006, ADR-007, ADR-010; ADR-011, ADR-012 e ADR-013 (todas com status `proposto`: citadas só como propostas pendentes, nunca como regra) |
| Documentos irmãos | `spec/format-v0.md` (C-006), `spec/sync-v0.md` (C-007), `spec/threat-model.md` (C-008), todos em rascunho. Referências a eles usam os IDs deles: `format QA-n`, `sync Q-n`, `TM L-n`/`TM T-n`. Onde este contrato depende de algo que eles deixam aberto, há uma questão em aberto aqui que aponta para a de lá |

> Local: `plan.md` §1 não reserva arquivo para o contrato da fachada. Ele fica em `spec/` porque é documentação pública versionada junto com a tag do core (ADR-010, "uma tag do core = uma versão da spec + dos crates + dos tokens").

Convenções:
- "DEVE", "NÃO DEVE", "PODE" são normativos.
- Cada item normativo traz a origem entre colchetes, ex.: `[H2, RS-07]`. Item sem origem direta é decisão deste contrato e está marcado `[C-005]`, com a justificativa ao lado.
- Assinaturas em pseudo-Rust. Não são código de produção; a implementação (C-034, C-038, C-045, C-056, C-057, C-059) pode ajustar nomes de tipos internos, mas não a semântica.
- Afirmações sobre o que o flutter_rust_bridge 2.12 consegue mapear estão marcadas **(FRB: a confirmar)**.

---

## 1. Escopo e fronteira

1.1. `vault-engine` é a **única** API que as UIs enxergam. `lockmesh-desktop` e `vault-ffi` (no `lockmesh-app`) dependem só de `vault-engine` e `vault-tokens` [doc principal "Estrutura do repositório", ADR-010, plan.md §1].

1.2. Consequência da regra de dependência: `vault-engine` depende diretamente de `vault-core`, `vault-sync`, `vault-store`, `vault-transport` e `vault-kdbx`, mas **não** de `vault-crypto` nem de `vault-format` (plan.md §1). Portanto:
- todo tipo que aparece numa assinatura deste contrato DEVE ser definido em `vault-engine` ou reexportado por ele; os consumidores nunca importam `vault-core` & cia. [plan.md §1, C-005];
- o contrato não expõe KDF, key slots, calibração, envelopes nem CBOR. Calibração do Argon2id é efeito interno de `vault_create`/`change_password` [H1, RS-01];
- se a implementação precisar de algo de `vault-crypto`/`vault-format` no engine, isso vem transitivamente por `vault-sync`/`vault-store`. Se a implementação concluir que precisa de aresta direta, ver **Q-01**.

1.3. Fora do contrato v0 [spec.md §3 "Fora"]: S3, SFTP, servidor próprio, KDBX "abrir direto", checkpoint anti-rollback, passkeys (implementação), autofill, `vault-ffi`, compartilhamento entre pessoas.

---

## 2. Princípios do contrato

| # | Princípio | Origem |
|---|---|---|
| P1 | Handles opacos; nada de estado global de "o cofre aberto"; vários cofres abertos com handles independentes | H2, RF-09, doc principal "Cofres múltiplos", ADR-007 |
| P2 | Listas e buscas devolvem DTOs **sem segredos**; segredos saem sob demanda, campo a campo, como `SecretBytes` | H4, ADR-007 |
| P3 | Nenhum segredo em `Debug`, `Display`, mensagem de erro, evento ou log | RS-07 |
| P4 | Erros num enum estável `VaultError`, sem payload secreto | RF-09, ADR-007 |
| P5 | Todo dado de entrada da API (vindo da UI/FFI), de `.kdbx`, do endpoint e de arquivos é não confiável: validado em tamanho, formato e versão; nenhum pânico atravessa a API | RS-08 |
| P6 | Material de chave (VK em qualquer forma, KEK, subchaves) nunca passa pela VM do Dart; a chave bruta só existe atrás da feature `native-slot` | ADR-007, RF-19, TM L-20 |
| P7 | Credenciais de endpoint nunca são persistidas pelo core | RF-15, plan.md §3.5 |
| P8 | Sem chamadas de rede fora do transporte de sync; sem telemetria | regras do projeto |
| P9 | Assinaturas FFI-amigáveis: sem genéricos, lifetimes, referências ou trait objects na superfície; tipos concretos, enums e structs simples | ADR-007, C-005 |

---

## 3. Tipos básicos

### 3.1 Segredos

```rust
/// Bytes secretos. Zerados no Drop. Sem Clone implícito.
pub struct SecretBytes(/* Zeroizing<Vec<u8>> ou secrecy::SecretBox<[u8]> */);
impl SecretBytes {
    pub fn from_vec(v: Vec<u8>) -> SecretBytes;   // assume posse e zera v ao descartar
    pub fn expose(&self) -> &[u8];                // único acesso ao conteúdo
    pub fn len(&self) -> usize;
}
impl Debug for SecretBytes   // imprime "SecretBytes([REDACTED])", nunca o conteúdo nem o tamanho
// NÃO implementa: Display, Clone, Serialize, PartialEq (comparação, se precisar, só em tempo constante e interna)
```

Invariantes [RS-06, RS-07]:
- S1. Todo valor secreto que entra ou sai da API é `SecretBytes` (senha, recovery key, valor de campo protegido, código TOTP, senha gerada, credencial de endpoint, VK da API `native-slot`).
- S2. Ao entrar, a implementação converte para tipos `zeroize`/`secrecy` antes de qualquer outro uso; ao sair, entrega a posse ao chamador. Cópias intermediárias são zeradas.
- S3. Texto secreto é UTF-8 em bytes; a API não aceita `String` para segredos (a `String` do Dart é imutável e não zerável, ADR-007).
- S4. `expose()` não DEVE ser chamado para formatar logs ou erros. O teste "segredo nunca aparece em Debug/log/erro" (C-037) cobre isto.
- S5. Buffers de segredo de vida longa (VK e subchaves do handle, credenciais de endpoint em memória) usam `mlock` em **melhor esforço**, atrás de feature por plataforma; falha do `mlock` não é erro da API [RS-06, plan.md §2].

### 3.2 Identificadores (não secretos)

```rust
pub struct VaultHandle(u64);   // opaco; ver §4
pub struct ProfileId([u8; 16]);   // aleatório, local do dispositivo
pub struct EndpointId([u8; 16]);  // aleatório, local do perfil
pub struct VaultId([u8; 16]);     // do header do cofre
pub struct DeviceId(Vec<u8>);     // opaco; largura e geração em sync Q-02 / format QA-14 (≤ 32 bytes validados).
                                  // PROPOSTA (format QA-14, não decidida): largura fixa de 16 bytes aleatórios,
                                  // igual em format/sync; se aceita, vira `DeviceId([u8; 16])` e entrada ≠ 16 → InvalidInput
pub struct ItemId([u8; 16]);      // UUID v4 = UUID do KDBX [ADR-003, plan.md §2]
pub struct GroupId([u8; 16]);     // idem
pub struct AttachmentId([u8; 16]);
pub struct HistoryEntryId(Vec<u8>);  // opaco e estável: identifica a entrada, não a posição (≤ 64 bytes)
pub struct FieldKey(String);      // "title" | "username" | "password" | "url" | "notes" | "otp" | "custom:<nome>" ...
```

- IDs são valores, não capacidades: saber um `ItemId` não dá acesso a nada sem um handle válido [C-005].
- `HistoryEntryId` NÃO DEVE ser posicional: depois de merge ou poda, um ID antigo ou aponta para a mesma entrada ou não existe mais (→ `NotFound`/`Conflict`), nunca para outra entrada. O conteúdo é opaco para o consumidor; a implementação o deriva da identidade da entrada definida no formato/sync (hoje `HistoryEntry.at`, um `Hlc` com `device`, format 9.6; a recomendação de sync Q-06 é identificar pelo dot). Ver **Q-18** [ADR-003, C-005].
- `FieldKey` segue format 9.2: nomes padrão `title`, `username`, `password`, `url`, `notes`, `otp`; campos do usuário `custom:<nome>` (nome de 1 a 128 bytes UTF-8, sem caracteres de controle). Outros nomes sem prefixo são **reservados**: o engine os preserva e expõe como somente leitura (IS6b), mas não aceita criá-los → `InvalidInput` [format 9.2, RS-08; limite provisório, ver Q-11].
- No FFI, IDs de 16 bytes viajam como `Uint8List(16)` ou string hex **(FRB: a confirmar)**; o comprimento é validado na entrada → `InvalidInput`.

### 3.3 `FileRef`

```rust
pub enum FileRef {
    Path(String),   // caminho absoluto, UTF-8. Desktop; iOS com acesso security-scoped já obtido pelo nativo
    Fd(i32),        // descritor de arquivo aberto. Android SAF (detachFd)
}
```

Origem: plan.md §3.8 ("caminho ou descritor (SAF no Android)"), doc principal "Integrações nativas mobile".

Invariantes [C-005, RS-08]:
- F1. **Posse do `Fd`:** ao chamar uma função com `FileRef::Fd`, a posse do descritor passa ao core, que o fecha **exatamente uma vez**, inclusive em caminho de erro e cancelamento. O chamador NÃO DEVE usá-lo nem fechá-lo depois da chamada.
- F2. `Path` DEVE ser absoluto; relativo → `InvalidInput`. O core não segue o caminho para fora do que foi pedido (sem expansão de `~`, sem variáveis).
- F3. Conteúdo lido via `FileRef` é não confiável: tamanho máximo verificado antes de ler por inteiro (`LimitExceeded`).
- F4. `FileRef` pode aparecer em logs internos? Não: caminhos podem conter nome de usuário e nomes de arquivo sensíveis; erros e eventos não carregam caminho [RS-07, C-005].
- F5. `FileRef` serve a **um arquivo**. Pasta de endpoint via SAF (árvore de documentos) não cabe em `FileRef`: ver **Q-09**.
- F6. `Fd` DEVE passar por `fstat` antes de qualquer leitura ou escrita: só **arquivo regular** é aceito; diretório, pipe, socket, dispositivo de caractere/bloco ou qualquer outro tipo → `InvalidInput`. F1 continua valendo: o descritor é fechado também nesse caminho de erro [TM L-22, parecer da Segurança].
- `Fd` só existe em Unix; no Windows, `Fd` → `Unsupported` [C-005].

### 3.4 `Unlock`

```rust
/// Desbloqueio público: tudo o que uma pessoa digita ou escolhe na UI.
pub enum Unlock {
    Password(SecretBytes),                       // UTF-8
    PasswordAndKeyFile(SecretBytes, FileRef),
    RecoveryKey(SecretBytes),                    // forma textual digitada pela pessoa
}

/// Desbloqueio por chave bruta (o "Unlock::RawKey" de RF-02/H15/plan.md).
/// Existe SÓ com a feature `native-slot` e SÓ por função própria (§5.4),
/// nunca como variante de `Unlock`.
#[cfg(feature = "native-slot")]
pub struct RawVaultKey(/* privado */ SecretBytes);   // VK bruta, 32 bytes; campo NÃO público

#[cfg(feature = "native-slot")]
impl RawVaultKey {
    /// Único construtor. Assume a posse de `bytes`; tamanho ≠ 32 → InvalidInput
    /// (e `bytes` é zerado também nesse caminho). Sem Debug revelador, Clone ou Display.
    pub fn new(bytes: SecretBytes) -> Result<RawVaultKey, VaultError>;
}
```

Origem: plan.md §3.8, RF-02, H2, H3, H15, ADR-005, ADR-007, TM L-20/T-46.

Invariantes:
- U1. Falha de autenticação devolve **sempre** `WrongKey`, sem distinguir senha errada, key file errado, recovery key errada ou chave bruta errada [H2]. Falha de **leitura** do key file (não existe, sem permissão) é `Io`, pois não revela nada sobre o segredo [C-005].
- U2. Chave bruta com tamanho ≠ 32 → `InvalidInput` em `RawVaultKey::new`, antes de qualquer operação criptográfica; como o campo é privado, não há `RawVaultKey` de tamanho inválido. Com 32 bytes, é verificada contra o MAC do header (subchave `header-mac`, plan.md §3.1); MAC inválido → `WrongKey`. Comparação de MAC em tempo constante [RS-06].
- U3. A chave bruta **não** grava nada no header e não é sincronizada [H15, RF-02, ADR-005, format §4.3 "slot biométrico NÃO é um slot do header"].
- U4. **Proposta de resolução da TM L-20, pendente de aprovação do usuário (D-11, Q-30).** `Unlock` (o tipo que `vault-ffi` espelha para o Dart) **não tem** variante de chave bruta, em nenhuma configuração de features. O desbloqueio por chave bruta é a função `vault_open_raw_key` (§5.4), compilada só com `native-slot`. Assim, mesmo com a unificação de features do Cargo no `.so` do app, espelhar `Unlock` no FRB não leva a chave bruta para o Dart; para expô-la seria preciso escrever um wrapper explícito em `vault-ffi`, o que §5.4 NS3 proíbe e o CI do app verifica [ADR-007, H15, RF-19; Desvios D-02 e D-11].
- U5. Normalização: format §8.1 regra 8 diz que a spec "não aplica normalização Unicode" a `tstr` do CBOR; para a senha que entra no Argon2id, a format QA-6 cobre a **entrada do KDF** (como key file e senha se combinam) mas **não** a normalização Unicode da senha. A ADR-011 (status `proposto`), QA-6, propõe `P = SHA-256(key_file) ‖ senha_NFC` (e `P = senha_NFC` sem key file), com a normalização NFC feita **dentro do `vault-engine`**, nunca na UI. Enquanto a ADR-011 não for aceita, a regra é **pendente**: o contrato só fixa que a UI entrega os bytes UTF-8 como digitados e que qualquer normalização acontece no engine (**Q-02**). Codificação textual da recovery key: format QA-7, TM L-13 (**Q-03**).

---

## 4. Handles e ciclo de vida

### 4.1 `Engine`

```rust
pub struct EngineConfig {
    pub data_dir: String,        // diretório interno do app: perfis, réplicas locais, estado de sync
    pub device_name: String,     // nome legível para meta.rec (não secreto; 1..=64 bytes)
    pub limits: Limits,          // §10
}
// O limite de avanço do HLC (RS-12) NÃO é configuração do Engine: é `config` do cofre
// (`meta.rec`, chave 3 `hlc_max_skew_ms`, format 9.5.1). PROVISÓRIO: valor padrão, faixa e
// se fica no cofre ou no dispositivo estão abertos em sync Q-01. Ver §5.13.

impl Engine {
    pub fn new(cfg: EngineConfig) -> Result<Engine, VaultError>;
    pub async fn shutdown(&self);   // bloqueia todos os handles (Locked{EngineShutdown}) e zera credenciais em memória
}
```

- E1. `Engine` é `Send + Sync`; os métodos recebem `&self`. Uma instância por processo é o uso previsto [C-005].
- E2. Um `data_dir` só pode ser usado por um `Engine` por vez (trava consultiva no diretório). Segunda instância → `InUse` [C-005; evita duas escritas concorrentes na mesma réplica, ex.: duas janelas do desktop].
- E3. `Engine` recebe adapters por injeção apenas em testes (feature de teste interna, não exposta aos apps); em produção, os adapters (`FolderStore`, `WebDavStore`) são montados a partir dos perfis [plan.md §3.8 "recebe adapters por injeção", C-005; desvio D-18].

### 4.2 `VaultHandle`

- H1. `VaultHandle(u64)` é emitido por `vault_create`, `vault_open`, `vault_join` e, com `native-slot`, `vault_open_raw_key`. Valores são monotônicos e **nunca reutilizados** durante a vida do `Engine` [C-005].
- H2. O handle é posse do `Engine` (registro interno). O consumidor guarda só o número. Não há `Drop` no lado do consumidor; o handle morre em `vault_lock`, `lock_all`, `shutdown` ou falha fatal.
- H3. Chamada com handle bloqueado, desconhecido ou de outra instância → `Locked` [C-005; não distinguir evita oráculo sobre handles].
- H4. Um perfil só tem um handle aberto por vez. `vault_open`/`vault_join` num perfil já aberto → `AlreadyOpen` [C-005; evita dois estados em memória para a mesma réplica].
- H5. Bloquear (`vault_lock`) zera todo material de chave e todo segredo decifrado associado ao handle, cancela operações em curso do handle (que terminam com `Cancelled`), emite `Event::Locked` e encerra o stream de eventos do handle [H2, RF-09].
- H6. Bloquear um handle não afeta os outros [H2].
- H7. Auto-lock por inatividade e bloqueio ao ir para segundo plano são **política do app** (doc principal "Desktop", `subs.rs`); o engine oferece `vault_lock` e `lock_all` [C-005].
- H8. **`SessionId`**: citado no doc principal (fronteira Flutter-Rust) sem definição. Este contrato não define `SessionId`; o único handle é `VaultHandle`. Ver **Q-15**.

---

## 5. Superfície pública

Funções marcadas `async` fazem KDF, I/O de disco ou rede; as síncronas trabalham só sobre estado em memória e DEVEM ser rápidas. Exceção: `Engine::new` é síncrona e faz I/O curto em `data_dir` (trava e leitura dos perfis); deve ser chamada na inicialização, fora da thread de UI quando possível. (Desvio em relação ao rascunho: ver D-05.)

### 5.1 Perfis e credenciais de endpoint

```rust
pub struct Profile {
    pub id: Option<ProfileId>,           // None = novo
    pub name: String,                    // rótulo local, não secreto
    pub endpoints: Vec<Endpoint>,
}
pub struct Endpoint {
    pub id: Option<EndpointId>,
    pub kind: EndpointKind,
    pub scope: Scope,                    // Lan | Cloud  (timeouts de sondagem ~300 ms / ~2 s) [H11]
    pub priority: u8,                    // menor = preferido [ADR-004]
    pub mode: EndpointMode,              // Failover | Mirror [ADR-004]
}
pub enum EndpointKind {
    Folder { path: String },             // pasta local/montada [RF-13]
    WebDav { url: String },              // https obrigatório fora de loopback (definição em PR6) [RS-10]; sem credencial na URL
}
pub enum Scope { Lan, Cloud }
pub enum EndpointMode { Failover, Mirror }

pub struct ProfileSummary {
    pub id: ProfileId,
    pub name: String,
    pub vault_id: Option<VaultId>,       // None antes de create/join
    pub endpoints: Vec<EndpointSummary>, // kind, scope, priority, mode, has_credentials: bool
    pub has_local_replica: bool,
}

pub struct EndpointCredential {
    pub username: SecretBytes,
    pub secret: SecretBytes,             // senha ou app-password do WebDAV
}

impl Engine {
    pub fn profiles(&self) -> Vec<ProfileSummary>;
    pub async fn profile_upsert(&self, p: Profile) -> Result<ProfileId, VaultError>;
    pub async fn profile_remove(&self, id: ProfileId, delete_local_replica: bool) -> Result<(), VaultError>;

    // Credenciais: só em memória, por perfil+endpoint. Nunca gravadas pelo core.
    pub fn endpoint_credentials_set(&self, p: ProfileId, e: EndpointId, c: EndpointCredential) -> Result<(), VaultError>;
    pub fn endpoint_credentials_clear(&self, p: ProfileId, e: Option<EndpointId>);
}
```

Origem: RF-14, RF-15, H11, ADR-004, plan.md §3.5 e §3.8.

Invariantes:
- PR1. Perfis ficam **no dispositivo**, não no cofre [doc principal "Endpoints"]. São persistidos pelo core em `data_dir`, **sem credenciais** [RF-15].
- PR2. `profiles()` nunca devolve credencial; só `has_credentials` [RF-15, C-005].
- PR3. Credenciais vivem só em memória do `Engine`, como `SecretBytes`; `endpoint_credentials_clear` e `shutdown` as zeram. O app as lê do chaveiro do SO e as reenvia a cada início de processo [RF-15, plan.md §3.5].
- PR4. Se uma operação de sync precisa de credencial ausente, o endpoint é tratado como indisponível e o engine emite `Event::CredentialsRequired { profile, endpoint }`; não há chamada reversa (callback) do Rust para a UI [C-005; push é mais simples na fronteira FFI].
- PR5. Credencial rejeitada pelo servidor (401/403) → `Event::CredentialsRequired` + erro `Network` na operação; a credencial **não** aparece em erro, evento ou log [RS-07].
- PR6. **Pendente da ADR-013 (status `proposto`).** URL WebDAV com `userinfo` (`https://user:pass@...`) → `InvalidInput`; `http://` fora de loopback → `InvalidInput`, **também na LAN** [RS-10, ADR-013 opção A proposta, C-005]. Posição conservadora para a TM L-10 (credenciais Basic trafegariam em claro na LAN); fica pendente até o usuário decidir a ADR-013 (SEG-14).
  - **Loopback, enquanto não houver decisão:** só **IP literal** na URL, em `127.0.0.0/8` ou `::1`. Qualquer nome de host, inclusive `localhost`, é tratado como não loopback (`http://` → `InvalidInput`).
  - `profile_upsert` **não** resolve nomes por DNS: uma consulta de rede no cadastro conflitaria com P8 (sem rede fora do transporte de sync) e seria TOCTOU (a resolução pode mudar entre o cadastro e a conexão). Aceitar `localhost` por nome (resolvido localmente, RFC 6761) e IPv4 mapeado em IPv6 (`::ffff:127.0.0.1`) são alternativas **em aberto** na ADR-013 ("Em aberto").
  - Se o usuário escolher a **opção B** da ADR-013 (pin SPKI com confirmação TOFU para NAS autoassinado), `Endpoint`/`Profile` e `EndpointSummary` ganham o pin e o contrato ganha um fluxo de confirmação/troca de pin; isso exige revisão deste arquivo (**Q-31**).
  - **Redirect que rebaixa o esquema** (`https://` → `http://`) ou sai de loopback: a validação de PR6 vale para a URL cadastrada, mas um redirect na conexão a contornaria. A regra (recusar todo redirect para `http://` fora de loopback e não reenviar credencial a outro host) está **em aberto na ADR-013** e é tema da C-055 (transporte WebDAV); o contrato só exige que o transporte não contorne PR6 por redirect.
- PR6a. Persistência dos perfis (TM L-11): ficam em `data_dir` em claro, sem credenciais; o conteúdo é URL/caminho, nomes, escopo, prioridade, modo, `vault_id` e `DeviceId`. Estado de sync e réplica local ficam em `data_dir` também; a réplica é cifrada como no endpoint. Cifrar os perfis com chave do chaveiro do SO fica como **Q-16**.
- PR7. Validação de `profile_upsert`: até `Limits::max_endpoints` endpoints, nomes 1..=64 bytes, URL ≤ 2 KiB; `kind` de um endpoint existente não muda (remove e cria outro) [RS-08, C-005].
- PR8. Desvio: o rascunho do plan.md põe credenciais **dentro** de `Profile`. Aqui ficam fora (D-03).

### 5.2 Criar, abrir, conectar e bloquear

```rust
pub struct CreateVault {
    pub profile: ProfileId,              // perfil sem réplica local
    pub name: String,                    // nome do cofre (vai cifrado em meta.rec)
    pub password: SecretBytes,
    pub key_file: Option<FileRef>,
}
pub struct Created {
    pub handle: VaultHandle,
    pub recovery_key: SecretBytes,       // exibida UMA vez [H1]
}

impl Engine {
    pub async fn vault_create(&self, req: CreateVault) -> Result<Created, VaultError>;
    pub async fn vault_open(&self, profile: ProfileId, unlock: Unlock) -> Result<VaultHandle, VaultError>;
    pub async fn vault_join(&self, profile: ProfileId, unlock: Unlock, op: Option<OpId>) -> Result<VaultHandle, VaultError>;
    pub fn vault_lock(&self, h: VaultHandle);
    pub fn lock_all(&self);
    pub fn vault_info(&self, h: VaultHandle) -> Result<VaultInfo, VaultError>;
}

pub struct VaultInfo {
    pub vault_id: VaultId,
    pub profile: ProfileId,
    pub name: String,
    pub format_version: u32,
    pub opened_with: UnlockKind,         // Password | PasswordAndKeyFile | RecoveryKey | LocalSlot (só o rótulo, sem bytes)
    pub device_id: DeviceId,
}
```

`vault_create` [H1, RF-01, RF-02, RS-01]:
- VK aleatória de 256 bits; slot de senha (+ key file) e slot de recovery no header; Argon2id calibrado no dispositivo (m = 64 MiB, t ≥ 3, alvo ~1 s, `p` conforme C-021).
- Cria a réplica local do perfil; nada vai ao endpoint antes do primeiro `sync_now`.
- Perfil que já tem réplica local → `AlreadyExists`.
- A `recovery_key` sai **uma única vez**; o core não guarda a forma textual e não oferece "mostrar de novo" (só `recovery_key_regenerate`, §5.3).
- Política de força mínima da senha: ver **Q-12**.

`vault_open` [H2, RF-02]:
- Abre a réplica local do perfil. Perfil sem réplica → `NotFound` (use `vault_join`).
- Não exige rede. Não sincroniza implicitamente [C-005; o app decide quando chamar `sync_now`].
- Header com versão de formato desconhecida → `Unsupported`; header estruturalmente malformado → `Corrupt`; falha no desembrulho do slot → `WrongKey`; slot desembrulhado com sucesso mas MAC do header inválido → `Corrupt` (o header foi adulterado) [RF-01, U1]. Exceção: em `vault_open_raw_key` (§5.4) não há slot a desembrulhar, então MAC inválido → `WrongKey` (U2).

`vault_join` [H14, RF-18]:
1. Sonda os endpoints do perfil em paralelo (timeouts por escopo) e lê o `header` [H11, ADR-004].
2. Se os endpoints que respondem divergem em `vault_id` → `VaultMismatch`; nenhum responde → `Network`; nenhum tem cofre → `NotFound` [C-005; comportamento em divergência aberto em sync Q-15].
3. Desbloqueia com `unlock` contra o header remoto (não confiável: validação completa de tamanho, versão e limites de `KdfParams` antes de rodar o KDF) [RS-08, format §4.4, §8.4]. O `vault_id` da sondagem **não autentica** o endpoint (sync §12.7); só depois do desbloqueio o MAC do header é verificado, e MAC inválido → `Corrupt`.
4. Cria réplica local nova, baixa os registros, registra o dispositivo em `meta.rec` e grava `vault_id` no perfil.
5. Perfil que já tem réplica local → `AlreadyExists`.
- **Canal de eventos e progresso:** `vault_join` ainda não tem handle, então não pode usar `events(h)`. Ele usa um **stream por operação** (§5.10): o chamador cria um `OpId` com `op_new(OpKind::Join)`, assina `op_events(op)` e passa `Some(op)` a `vault_join`. Os `OpEvent` (progresso, `CredentialsRequired`, `ClockSkew`) chegam por esse stream, que termina com `OpEvent::Finished` quando `vault_join` retorna (com sucesso ou erro). Só depois do `Ok` o handle novo passa a ter o seu `events(h)`. Com `op = None`, a operação roda sem progresso e sem cancelamento explícito [C-005].
- Cancelável por `op_cancel(op)` (§5.10).
- Não há variante de `vault_join` por chave bruta [C-005: o slot biométrico é local e pressupõe réplica existente].
- Como o `DeviceId` novo é gerado e registrado sem conflitar com outro registro concorrente é sync Q-02; o contrato só exige que, ao retornar `Ok`, o dispositivo esteja na réplica local e suba no próximo `sync_now`.
- Falha no meio (rede, cancelamento) NÃO DEVE deixar réplica parcial que `vault_open` aceite como completa [C-005].

### 5.3 Credenciais do cofre (senha, recovery)

```rust
pub struct NewPassword {
    pub password: SecretBytes,
    pub key_file: Option<FileRef>,
}

impl Engine {
    pub async fn change_password(&self, h: VaultHandle, current: Option<Unlock>, new: NewPassword) -> Result<(), VaultError>;
    pub async fn recovery_key_regenerate(&self, h: VaultHandle, current: Unlock) -> Result<SecretBytes, VaultError>;
}
```

- CP1. Trocar a senha reescreve só o slot de senha e o MAC; não recifra registros [H3, ADR-005, format §4.3]. O header alterado sobe no próximo `sync_now` [C-005; propagação do header aberta em sync Q-14].
- CP2. `current` DEVE ser `Some` com uma credencial que desbloqueie o header (senha, senha + key file ou recovery key), **exceto** quando o handle foi aberto com `RecoveryKey` nesta sessão, caso em que PODE ser `None` (fluxo de recuperação, H3). Como `Unlock` não tem chave bruta (U4), a chave bruta nunca serve de `current`; handle aberto por `vault_open_raw_key` sempre exige `current` [C-005; recomendação de segurança, ver ponto SEG-03].
- CP3. `current` errado → `WrongKey`.
- CP4. `recovery_key_regenerate` substitui o slot de recovery e invalida a recovery key anterior **nas cópias futuras do header**; exige `current` [C-005; ver SEG-04 sobre cópias antigas do header].
- CP5. Troca concorrente de senha em dois dispositivos: o header não tem `vv` e a regra está aberta em sync Q-14 / TM L-09 (recomendação de lá: escrita condicional e conflito explícito, nunca merge silencioso de slots). Ver **Q-04**. Se a regra adotada for "conflito explícito", o contrato precisará de um evento e de uma função de resolução de header (revisão deste arquivo).
- CP6. Parâmetros do Argon2id na troca de senha (reaproveitar os do header ou recalibrar): TM L-05; recomendação deste contrato é recalibrar no dispositivo que troca, com piso definido pelo formato (format QA-8).

### 5.4 API restrita `native-slot`

```rust
#[cfg(feature = "native-slot")]
pub struct LocalSlotKey {
    pub vault_id: VaultId,
    pub key: SecretBytes,                // VK, 32 bytes
}

#[cfg(feature = "native-slot")]
impl Engine {
    /// Exporta a VK para o nativo embrulhá-la no Keystore/Secure Enclave.
    pub fn vault_key_for_local_slot(&self, h: VaultHandle) -> Result<LocalSlotKey, VaultError>;
    /// Abre a réplica local com a VK desembrulhada pelo nativo ("Unlock::RawKey" de RF-02/H15).
    pub async fn vault_open_raw_key(&self, profile: ProfileId, key: RawVaultKey) -> Result<VaultHandle, VaultError>;
}
```

Origem: H15, RF-02, RF-19, plan.md §3.8, ADR-005, ADR-007, TM L-20/T-46/S-12/Z-07.

**As duas direções da chave bruta ficam atrás de `native-slot`.** A VK só entra ou sai do engine por estas duas funções, e nenhuma delas pode ser alcançada a partir da ponte Dart (NS3). `vault_open_raw_key` segue as regras de `vault_open` (§5.2) e de U1–U3; perfil sem réplica local → `NotFound`.

Invariantes verificáveis:
- NS1. A feature `native-slot` de `vault-engine` **não** está em `default`. Verificável por `cargo metadata` / `cargo tree -e features` no CI do core [RF-19].
- NS2. `vault-cli` não habilita `native-slot`; o desktop não habilita `native-slot` (checagem no CI de cada repo) [RF-19, C-005].
- NS3. No `lockmesh-app`, a crate nativa (`vault-native`, UniFFI) habilita a feature. Como o Cargo **unifica features** no mesmo grafo, `vault-ffi` também compila com o símbolo disponível. A garantia real é: **o módulo de API do FRB em `vault-ffi` NÃO DEVE chamar, envolver nem reexportar `vault_key_for_local_slot`, `vault_open_raw_key`, `LocalSlotKey` nem `RawVaultKey`**, e o CI do app DEVE falhar se algum desses nomes (ou um DTO com bytes de chave) aparecer nos arquivos de API do FRB ou no código Dart gerado [ADR-007, RF-19, TM L-20; tarefa do repositório do app]. Requisitos concretos para esse CI [parecer da Segurança]:
  - (i) a configuração do FRB restringe `rust_input` ao módulo `crate::api` de `vault-ffi` (nada de `vault_engine` nem de outros módulos) **(FRB: a confirmar)**;
  - (ii) `pub use vault_engine::*` (ou glob equivalente que reexporte o engine) é proibido em `vault-ffi`; reexportações são nominais;
  - (iii) a checagem por nome (grep) roda sobre os arquivos de `crate::api`, sobre o `frb_generated.rs` e sobre todo o código Dart gerado.
- NS3a. Como `Unlock` não tem variante de chave bruta (U4), espelhar `Unlock` no FRB é seguro em qualquer combinação de features (o risco evitado, de o FRB espelhar uma variante `cfg`-condicional ativada pela unificação, é **FRB: a confirmar**). Isso torna NS3 uma checagem de **ausência de wrapper**, e não de "não usar uma variante de um enum compartilhado", que seria mais frágil [C-005].
- NS4. `vault_key_for_local_slot` só funciona com handle desbloqueado; senão `Locked`. Além disso [parecer da Segurança, SEG-01], o handle DEVE ter sido aberto **nesta sessão** por senha, senha + key file ou recovery key (`vault_open`/`vault_join` com `Unlock::Password`, `Unlock::PasswordAndKeyFile` ou `Unlock::RecoveryKey`, ou `vault_create`), **nunca** por `vault_open_raw_key`, e a chamada DEVE acontecer dentro de uma **janela curta** contada a partir desse desbloqueio. O valor da janela e a variante de erro devolvida na recusa estão em aberto (**Q-26**). Assim a VK só é exportada logo depois de a pessoa provar que conhece um fator do header, e um slot biométrico não se renova sozinho a partir de outro slot biométrico.
- NS5. A VK devolvida é a mesma do cofre (não uma chave derivada), porque `vault_open_raw_key` precisa abrir o cofre com ela [H15]. Ela NÃO DEVE ser logada, nem persistida pelo core, nem enviada por evento. Cópias internas da VK recebida ou entregue são zeradas logo após o uso [TM Z-07].
- NS6. O slot resultante (VK embrulhada pelo Keystore/Secure Enclave) é guardado **pelo nativo**, associado a `vault_id`; o core não sabe que ele existe [H15, plan.md §3.1].
- NS7. O slot local sobrevive à troca de senha (a VK não muda, CP1). Revogar o slot é apagá-lo no nativo [ADR-005; ver SEG-02].
- NS8. A exigência de desbloqueio recente por fator do header antes de exportar a VK é invariante deste contrato (NS4, SEG-01). Pendentes: valor da janela e erro de recusa (Q-26).

Fluxo biométrico (informativo; vive no `lockmesh-app`): nativo autentica → desembrulha a cópia da VK → chama `vault-native` → `Engine::vault_open_raw_key(profile, RawVaultKey(..))` → `VaultHandle`. Como o handle chega ao Dart sem a VK passar pela VM do Dart é questão do app: ver **Q-05**.

### 5.5 Itens

```rust
pub enum ItemKind {                      // valores de format 9.3 [RF-06]
    Login, SecureNote, Card, Identity, SshKey,   // 1..=5, ativos
    Passkey,                                     // 6, RESERVADO: só leitura
    Unknown(u32),                                // 7..=1023 e outros: versão futura; só leitura
}
pub enum ItemAccess { Editable, ReadOnly }   // ReadOnly para Passkey e Unknown

pub enum TrashScope { Active, Trash, All }

pub struct Query {
    pub text: Option<String>,            // ≤ Limits::max_query_len
    pub group: Option<GroupId>,
    pub include_subgroups: bool,
    pub kinds: Vec<ItemKind>,            // vazio = todos
    pub tags: Vec<String>,               // AND
    pub scope: TrashScope,
    pub conflicts_only: bool,
    pub offset: u32,
    pub limit: u32,                      // ≤ Limits::max_page
}

pub struct ItemSummary {                 // SEM segredos
    pub id: ItemId,
    pub kind: ItemKind,
    pub access: ItemAccess,
    pub title: String,
    pub subtitle: String,                // username (Login), últimos 4 do cartão NÃO; ver IS1
    pub url_host: Option<String>,
    pub group: GroupId,
    pub tags: Vec<String>,
    pub trashed: bool,
    pub has_conflict: bool,
    pub has_otp: bool,
    pub attachment_count: u32,
    pub modified_ms: u64,                // derivado do maior HLC do item (não há campo próprio no formato)
}

pub struct ItemView {
    pub id: ItemId,
    pub kind: ItemKind,
    pub access: ItemAccess,
    pub group: GroupId,
    pub tags: Vec<String>,
    pub fields: Vec<FieldView>,
    pub attachments: Vec<AttachmentMeta>,
    pub history: Vec<HistorySummary>,
    pub trashed: bool,
    pub has_conflict: bool,
    pub modified_ms: u64,                // derivado: maior `wall_ms` entre os valores versionados do item
}
// Sem `created_ms`: o ItemRecord (format 9.2) não guarda data de criação (Q-25).
pub struct FieldView {
    pub key: FieldKey,
    pub protected: bool,
    pub read_only: bool,                 // chave reservada (format 9.2) ou item ReadOnly
    pub value: FieldValueView,
}
pub enum FieldValueView {
    Plain(String),                       // campo não protegido
    Hidden,                              // protegido: placeholder, sem comprimento [ADR-007]
}

pub enum FieldInput { Plain(String), Protected(SecretBytes) }
pub enum FieldChange {
    Set { key: FieldKey, value: FieldInput },
    Remove { key: FieldKey },
}
pub struct ItemEdit {
    pub id: Option<ItemId>,              // None = criar
    pub kind: Option<ItemKind>,          // obrigatório ao criar; imutável depois
    pub group: Option<GroupId>,          // mover = mudar parent [doc principal]
    pub tags: Option<Vec<String>>,       // LWW do conjunto [doc principal]
    pub changes: Vec<FieldChange>,       // patch: só os campos tocados
}

impl Engine {
    pub fn items_query(&self, h: VaultHandle, q: Query) -> Result<Vec<ItemSummary>, VaultError>;
    pub fn item_get(&self, h: VaultHandle, id: ItemId) -> Result<ItemView, VaultError>;
    pub fn field_reveal(&self, h: VaultHandle, id: ItemId, key: FieldKey) -> Result<SecretBytes, VaultError>;
    pub async fn item_save(&self, h: VaultHandle, edit: ItemEdit) -> Result<ItemId, VaultError>;
    pub async fn item_trash(&self, h: VaultHandle, id: ItemId) -> Result<(), VaultError>;
    pub async fn item_restore(&self, h: VaultHandle, id: ItemId) -> Result<(), VaultError>;
    pub async fn item_delete(&self, h: VaultHandle, id: ItemId) -> Result<(), VaultError>;   // tombstone
    pub fn item_history(&self, h: VaultHandle, id: ItemId) -> Result<Vec<HistorySummary>, VaultError>;
    pub fn history_field_reveal(&self, h: VaultHandle, id: ItemId, e: HistoryEntryId, key: FieldKey) -> Result<SecretBytes, VaultError>;
}

pub struct HistorySummary {
    pub entry: HistoryEntryId,
    pub at_ms: u64,
    pub device: DeviceId,
    pub is_conflict_loser: bool,         // marca `conflict` [H10]
    pub changed_fields: Vec<FieldKey>,
}
```

Origem: H4, H10, RF-05, RF-06, ADR-003, ADR-007, plan.md §3.8.

Invariantes:
- IS1. `ItemSummary` e `ItemView` nunca contêm valor de campo protegido, nem seu comprimento, nem prefixo/sufixo (ex.: "últimos 4 dígitos" do cartão) [H4, ADR-007, C-005].
- IS2. A busca (`Query::text`) só casa contra campos **não protegidos**, título, tags e URL. Casar contra protegidos criaria oráculo [C-005].
- IS3. Proteção padrão [C-005; tabela provisória, a validar com a Segurança]: `password` e `otp` em qualquer tipo, e `notes` em `SecureNote`, são protegidos; `custom:*` usa a flag `protected` informada [RF-06]. O formato só define as chaves `title`, `username`, `password`, `url`, `notes`, `otp` (format 9.2); campos próprios de `Card`, `Identity` e `SshKey` (número, CVV, chave privada...) **não têm nome padrão** ainda. Até format-v0 defini-los (**Q-17**), a UI os grava como `custom:*` com `protected = true` quando sensíveis. Questões do parecer da Segurança para **decisão do usuário**, que não mudam este invariante até serem decididas: proteger `notes` por padrão em **todos** os tipos, não só em `SecureNote` (**Q-28**); e exigir reautenticação antes de `kdbx_export` (**Q-29**, ver SEG-06).
- IS4. `ItemEdit` é um **patch**: só os campos em `changes` recebem novo HLC + dot. Isso evita sobrescrever campos que o sync acabou de fundir [ADR-003; C-005].
- IS5. Cada `item_save` que muda algo gera entrada de histórico (últimas N, configurável) [H4]. `item_save` sem mudanças efetivas é no-op e não gera histórico [C-005].
- IS6. **Exposição de `Passkey` e de `kind` desconhecido** [format 9.3 "aceitar, preservar, não interpretar; a forma como a fachada expõe é definida em C-005"; spec.md §3; RF-03, RF-06]:
  - (a) São **listados** por `items_query` como qualquer item (com `kind = Passkey` ou `Unknown(n)` e `access = ReadOnly`) e entram no filtro `Query::kinds`. Não ficam escondidos, para a pessoa saber que existem e não os apagar por engano.
  - (b) `item_get` devolve título e os campos não protegidos como `Plain`; campos protegidos como `Hidden`; **todos** com `read_only = true`. Chaves e dados que o engine não conhece não aparecem no DTO, mas continuam no registro.
  - (c) `field_reveal` e `history_field_reveal` em item `ReadOnly` → `Unsupported` [C-005; postura conservadora, porque o conteúdo de um passkey (chave privada) não tem semântica definida e não deve ir para a área de transferência; ver SEG-15].
  - (d) Operações **genéricas** do registro são permitidas, porque usam só valores versionados que o formato define para todo item (format 9.2): mover (`group`), `tags`, `item_trash`, `item_restore`, `item_delete`. O merge as trata como em qualquer item [format 9.3].
  - (e) Proibido (→ `Unsupported`): criar item com `kind = Passkey` ou `Unknown`; qualquer `FieldChange`; `attachment_add`/`attachment_remove`; mudar o `kind` de ou para esses valores [format 9.3 "NÃO DEVE criar... nem alterar o kind"]. Para os demais tipos, este contrato trata `kind` como imutável depois de criado (`ItemEdit.kind` só ao criar) [C-005; aberto em sync Q-13].
  - (f) `totp_now` em item `ReadOnly` → `Unsupported`. `kdbx_export` exporta esses itens? Ver **Q-21**.
- IS6b. Em item `Editable`, chaves sem prefixo `custom:` que não são padrão (reservadas, format 9.2) aparecem com `read_only = true`; `FieldChange` sobre elas → `Unsupported`; elas são preservadas [format 9.2, RF-03].
- IS7. `ItemKind` é fixo; personalização é por campos `custom:*` [RF-06, format 9.3, doc principal "Tipos fixos + `custom:*`"]. A H4 cita "(e `custom:*`)" junto da lista de tipos; a leitura adotada aqui é a da RF-06 (campos, não tipos). Ver **Q-19**.
- IS7b. `FieldChange::Remove` depende de "lápide de campo" no formato (sync Q-08): sem ela, o outro lado traz o campo de volta. Até sync Q-08 fechar, `Remove` é contrato, mas sua convergência não está garantida (**Q-22**).
- IS7a. `FieldChange::Set` com `FieldInput::Plain` numa chave protegida (por padrão, IS3, ou por flag já gravada) → `InvalidInput`. `title`, `username` e `url` são **sempre** não protegidos (alimentam `ItemSummary` e a busca, IS2): `FieldInput::Protected` neles → `InvalidInput`. Em `notes` fora de `SecureNote` e em `custom:*`, a variante de `FieldInput` define a flag `protected` [RF-06, C-005].
- IS8. `item_trash` é reversível (`trashed = true`); `item_delete` grava tombstone e apaga os campos; edição concorrente vence a exclusão no merge [ADR-003]. `item_delete` em item não `trashed` é permitido [C-005].
- IS9. `field_reveal` em campo inexistente → `NotFound`; em campo não protegido também funciona (devolve os bytes) [C-005; uniformiza o caminho de cópia para clipboard].
- IS10. "Favoritar" (H4) não existe no modelo de dados atual: ver **Q-06**. Até lá, nenhum campo `favorite` no contrato.
- IS11. Item ou grupo inexistente, ou `group` apontando para grupo inexistente/excluído → `NotFound`.

### 5.6 Grupos

```rust
pub struct GroupSummary {
    pub id: GroupId,
    pub parent: Option<GroupId>,         // None = grupo de nível superior (format 9.4: parent null = raiz)
    pub name: String,
    pub trashed: bool,
    pub item_count: u32,
}
pub enum ParentChange { Keep, TopLevel, Group(GroupId) }   // evita Option<Option<_>> na FFI
pub struct GroupEdit {
    pub id: Option<GroupId>,             // None = criar
    pub name: Option<String>,
    pub parent: ParentChange,            // ao criar, Keep = TopLevel
}

impl Engine {
    pub fn groups(&self, h: VaultHandle) -> Result<Vec<GroupSummary>, VaultError>;
    pub async fn group_save(&self, h: VaultHandle, edit: GroupEdit) -> Result<GroupId, VaultError>;
    pub async fn group_trash(&self, h: VaultHandle, id: GroupId) -> Result<(), VaultError>;
    pub async fn group_restore(&self, h: VaultHandle, id: GroupId) -> Result<(), VaultError>;
    pub async fn group_delete(&self, h: VaultHandle, id: GroupId) -> Result<(), VaultError>;
}
```

Origem: doc principal "Modelo de dados" (grupos são registros próprios; mover = mudar `parent`), format 9.4, RF-04, RF-05, H4 ("mover").

- G1. Nome de grupo não é segredo (fica cifrado no endpoint como qualquer registro, mas pode aparecer em DTO) [RS-05].
- G2. Mover um grupo para dentro de si mesmo ou de um descendente → `InvalidInput` (checagem local) [C-005].
- G3. Ciclos criados por **movimentos concorrentes** em dispositivos diferentes (A sob B num, B sob A noutro) só aparecem depois do merge; a regra determinística para quebrá-los é do protocolo e está aberta em **sync Q-17** (ver também **Q-07**). Até lá, `groups()` DEVE devolver uma árvore sem ciclos (grupos em ciclo aparecem como nível superior, só na visão, sem escrita automática) [C-005].
- G4. **PROVISÓRIO** [C-005; aberto em sync Q-09 e ADR-012 (proposto), ver **Q-08**]: semântica de `group_trash`/`group_delete` com filhos (itens e subgrupos). Regra provisória: `group_trash` leva os filhos junto para a lixeira; `group_delete` em grupo não vazio → `InvalidInput`.
- G5. **Níveis superiores (alinhado a format 9.4):** um grupo com `parent = null` é de nível superior; pode haver mais de um. Todo item tem `group` obrigatório (`ItemRecord.parent: Versioned<GroupId>`, format 9.2), e `vault_create` cria um grupo de nível superior inicial. A garantia "nenhum item fica sem grupo por ação local" depende da regra **provisória** de G4 (exclusão só de grupo vazio); se sync Q-09 decidir outra semântica, esta garantia é revista junto. Item cujo `parent` aponta para grupo inexistente (vindo do sync) aparece como item "sem grupo" na visão, sem escrita automática (sync Q-09). O mapeamento para a raiz única do KDBX (import: o grupo raiz do `.kdbx` vira um grupo de nível superior; export: vários níveis superiores ganham uma raiz sintética) fica para C-041/C-042 (**Q-08**) [format 9.4, ADR-006, C-005].

### 5.7 Anexos

```rust
pub struct AttachmentMeta {
    pub id: AttachmentId,
    pub name: String,                    // nome de exibição, não secreto (ver SEG-07)
    pub size: u64,
}

impl Engine {
    pub async fn attachment_add(&self, h: VaultHandle, item: ItemId, name: String, src: FileRef) -> Result<AttachmentId, VaultError>;
    pub async fn attachment_export(&self, h: VaultHandle, item: ItemId, att: AttachmentId, dst: FileRef) -> Result<(), VaultError>;
    pub async fn attachment_remove(&self, h: VaultHandle, item: ItemId, att: AttachmentId) -> Result<(), VaultError>;
}
```

Origem: H5, RS-05, RF-05 (`attachments` em `ItemRecord`), doc principal "Criptografia" (blobs por `HMAC(kname, conteúdo)`).

- A1. O conteúdo de anexo **nunca** cruza a API como bytes: entra e sai por `FileRef`, arquivo a arquivo. Isso o mantém fora da VM do Dart [C-005, ADR-007].
- A2. Blobs são imutáveis e deduplicados por `HMAC(k_blob-names, conteúdo)` (o `kname` do doc principal; format §5). O rótulo `blob-names` é **provisório**: os rótulos HKDF são format QA-2 (proposta em ADR-011, status `proposto`); o endereço não aparece em DTO [H5, RS-05].
- A3. Tamanho acima de `Limits::max_attachment_bytes` → `LimitExceeded`, verificado antes de ler tudo [RS-08].
- A4. `attachment_export` grava texto em claro no destino escolhido pela pessoa; é ação explícita da UI [C-005; ver SEG-06].
- A5. Remover um anexo é escrita de campo (`Versioned<Option<BlobRef>>` = `None`); o GC de blobs órfãos é do sync (C-007) [doc principal].

### 5.8 Conflitos

```rust
pub struct Conflict {
    pub item: ItemId,
    pub field: FieldKey,
    pub current_at_ms: u64,
    pub losers: Vec<HistoryEntryId>,     // perdedores marcados `conflict` no histórico
}
pub enum Resolution {
    KeepCurrent { item: ItemId, field: FieldKey },
    TakeLoser   { item: ItemId, field: FieldKey, entry: HistoryEntryId },
}

impl Engine {
    pub fn conflicts(&self, h: VaultHandle) -> Result<Vec<Conflict>, VaultError>;
    pub async fn conflict_resolve(&self, h: VaultHandle, r: Resolution) -> Result<(), VaultError>;
}
```

Origem: H10, RF-12, ADR-003, plan.md §3.8, sync §7, tarefa C-057.

- C0. `Conflict` e os eventos de conflito contêm **só identificadores** (`ItemId`, `FieldKey`, `HistoryEntryId`) e um instante; **nunca** valores, nem dos vencedores nem dos perdedores [sync §7 "NÃO DEVEM conter valores de campo, só identificadores", RS-07].
- C1. Valores em conflito saem só por `field_reveal`/`history_field_reveal`, sob demanda e campo a campo [ADR-007].
- C2. Perdedores nunca são podados enquanto o conflito não for revisado [doc principal "Histórico"].
- C3. `TakeLoser` é uma nova escrita (novo HLC + dot); resolver não apaga o perdedor do histórico, só marca a entrada como revisada (`HistoryEntry.reviewed`, format 9.6) [ADR-003, C-005]. Como a marca `conflict` e a marca "revisado" convergem entre réplicas está aberto em sync Q-06/Q-07 (lacuna mais séria daquela spec); até lá, `conflicts()` reflete o que a réplica local sabe (**Q-23**).
- C4. Se o item mudou desde a listagem (ex.: novo merge) e `entry` não existe mais → `Conflict` (o cliente relista) [C-005].
- C5. Sobrescrita sequencial nunca aparece aqui [H10].

### 5.9 Sync, dispositivos e eventos

```rust
pub struct SyncReport {
    pub endpoint: Option<EndpointId>,    // None = offline
    pub pulled: u32,
    pub pushed: u32,
    pub new_conflicts: u32,
    pub third_party_copies_merged: u32,  // H12
    pub mirrors_ok: Vec<EndpointId>,
    pub mirrors_failed: Vec<MirrorFailure>,
}
pub struct MirrorFailure {               // struct em vez de tupla: mapeamento FFI direto
    pub endpoint: EndpointId,
    pub error: VaultError,               // sem payload (ER1)
}

pub struct DeviceSummary {               // = DeviceEntry, format 9.5
    pub id: DeviceId,
    pub name: String,
    pub added_ms: u64,                   // `added.wall_ms`
    pub retired: bool,
    pub is_self: bool,
}
// "Visto por último" não existe no formato; depende de sync Q-11.

impl Engine {
    pub async fn sync_now(&self, h: VaultHandle) -> Result<SyncReport, VaultError>;
    pub fn events(&self, h: VaultHandle) -> Result<EventStream, VaultError>;
    pub fn devices(&self, h: VaultHandle) -> Result<Vec<DeviceSummary>, VaultError>;
}
```

Origem: H9, H11, H12, RF-09, RF-12, ADR-003, ADR-004, plan.md §3.6 e §3.8, tarefas C-056, C-057.

- SY1. `sync_now` faz pull + merge + push contra o endpoint escolhido pela sondagem e, em seguida, espelha para os endpoints `Mirror` disponíveis [ADR-004]. `sync_now` só retorna depois de terminar também o espelhamento (estado `Mirroring`); falha de um espelho não falha a chamada: o endpoint aparece em `SyncReport::mirrors_failed` com o erro. Não há rede do cofre depois do retorno de `sync_now`, e `vault_lock` cancela tudo (CA2) [C-005; política de falha de espelho e estado de sync por endpoint abertos em sync Q-15]. Sem endpoint disponível → `Ok` com `endpoint: None` e `Event::SyncStatus(Offline)`; não é erro [H11, C-005].
- SY2. Endpoint com `vault_id` diferente do perfil é ignorado e gera `Event::SyncStatus(Error(VaultMismatch))`; nunca sincroniza com cofre errado [ADR-004, sync §12.7; a ação exata (ignorar e avisar) é posição deste contrato, aberta em sync Q-15].
- SY3. Um dispositivo nunca regride para estado mais antigo do que já viu [RS-11]; dados remotos com versão de formato desconhecida → `Unsupported`, sem descartar campos desconhecidos [RF-03]. Para envelope com `env_version` desconhecido valem format §11 e sync §13 item 7 (parecer da Segurança registrado): ele nunca substitui o registro local conhecido, não é propagado a espelhos, gera `Unsupported` para aquele objeto (como isso aparece em `SyncReport`/eventos sem interromper o sync dos demais registros: **Q-27**) e o registro local continua sendo reenviado [format §11, sync §13 item 7, TM T-58].
- SY4. Sync periódico é política do app (doc principal `subs.rs`); o engine não agenda sync sozinho em 0.1.0 [C-005].
- SY5. Aposentar dispositivo perdido (para não travar o GC de tombstones) não tem função neste contrato: o formato já prevê `DeviceEntry.retired` (format 9.5), mas o efeito no GC está em sync Q-11. Ver **Q-10**.

```rust
pub enum Event {
    Locked { reason: LockReason },                         // User | All | EngineShutdown | Fatal
    SyncStatus(SyncState),
    ItemsChanged { items: Vec<ItemId>, groups: Vec<GroupId> },  // após merge ou edição; UI relista
    ConflictDetected { item: ItemId, fields: u32 },          // só ID e contagem; detalhes via conflicts()
    ClockSkew(ClockSkewInfo),                                // [RS-12, sync §5.2]
    CredentialsRequired { profile: ProfileId, endpoint: EndpointId },
    Progress { op: OpKind, done: u64, total: Option<u64> },  // sync, import, export, anexos (vault_join: só via OpEvent, §5.10)
    Lagged { dropped: u64 },                                 // consumidor lento: relistar tudo
}
pub enum SyncState { Idle, Probing, Pulling, Pushing, Mirroring, Offline, Error(VaultError) }

pub struct ClockSkewInfo {
    pub ahead_ms: u64,                   // quanto o HLC observado está à frente do relógio local
    pub limit_ms: u64,                   // `hlc_max_skew_ms` do cofre (format 9.5.1, chave 3)
    pub source_device: DeviceId,         // `device` do HLC observado (não secreto)
    pub endpoint: Option<EndpointId>,    // de onde veio o registro; None = réplica local
    pub local_clamped: bool,             // o HLC local atingiu o limite e parou de acompanhar
}
```

- EV1. Eventos não carregam segredo, título, nome de campo (nem padrão nem `custom:*`), caminho, URL nem credencial; só IDs aleatórios, contadores e enums [RS-07, sync §7]. Por isso `ConflictDetected` leva só `ItemId` e a contagem de campos; os `FieldKey` saem por `conflicts()`, que é chamada explícita com handle desbloqueado.
- EV1a. **`ClockSkew`** é emitido quando o engine observa (em pull, merge ou na réplica local) um HLC com `wall_ms` acima de `relógio_local + limit_ms` [sync §5.2, RS-12]. É **aviso**, não erro: não interrompe o sync nem muda o resultado do merge (o merge não depende do relógio local, sync §6 e Q-01). O engine emite no máximo um `ClockSkew` por `source_device` por `sync_now`, para não inundar o stream [C-005]. O que acontece com o valor adiantado (aceitar, quarentena) é sync Q-01; se virar quarentena, este evento ganha um campo na revisão do contrato. A UI deve sugerir corrigir o relógio do dispositivo de origem (`devices()` dá o nome).
- EV2. Um stream por handle; buffer limitado. Estouro descarta os mais antigos e emite `Lagged` [C-005].
- EV3. `Locked` é o último evento do stream; depois ele termina [invariante H5 de §4.2].
- EV4. `EventStream` em Rust é um `Stream` assíncrono; no FFI, vira `StreamSink<EventDto>` **(FRB: a confirmar)** [ADR-007].

### 5.10 Operações longas: stream por operação e cancelamento

```rust
pub struct OpId(u64);                    // opaco, monotônico, nunca reutilizado; não é capacidade sobre o cofre

pub enum OpEvent {                       // só IDs, contadores e enums (EV1)
    Progress { done: u64, total: Option<u64> },
    CredentialsRequired { profile: ProfileId, endpoint: EndpointId },
    ClockSkew(ClockSkewInfo),
    Finished,                            // último evento; o resultado vem pelo retorno da função
}

impl Engine {
    pub fn op_new(&self, kind: OpKind) -> OpId;
    pub fn op_events(&self, op: OpId) -> Result<OpEventStream, VaultError>;   // um assinante por OpId
    pub fn op_cancel(&self, op: OpId);   // idempotente; OpId desconhecido ou terminado: no-op
}
```

- OP1. O stream por operação é **o único canal de progresso e de cancelamento do `vault_join`** (não há handle). Para as demais operações longas, o progresso vem por `Event::Progress` no stream do handle e o cancelamento por `vault_lock`/descarte do future; aceitar `OpId` nelas só vale **depois que a Q-13 fechar** [C-005].
- OP2. Um `OpId` serve a uma única operação [C-005]:
  - reusá-lo em outra chamada → `InvalidInput`;
  - passar um `OpId` cujo `OpKind` (de `op_new`) diverge da operação chamada (ex.: `OpKind::Sync` em `vault_join`) → `InvalidInput`, antes de qualquer I/O;
  - segunda chamada a `op_events` no mesmo `OpId` → `InvalidInput` (um assinante por operação); a primeira assinatura continua válida;
  - `OpId` sem assinante em `op_events` só perde os eventos; a operação roda igual.
- OP3. Buffer limitado; estouro descarta progresso antigo, nunca `Finished` [C-005].
- Esta seção é **proposta** para fechar o canal de `vault_join` e parte de Q-13; o mapeamento de `OpEventStream` no FRB é **(FRB: a confirmar)**.

- CA1. Operações longas (`vault_join`, `sync_now`, `kdbx_import`, `kdbx_export`, `attachment_add`, `attachment_export`) são canceláveis e terminam com `Cancelled`, sem estado parcial visível [plan.md §3.8 `Cancelled`, C-005].
- CA2. Em Rust, descartar o future cancela. Para operações com handle, `vault_lock` cancela todas as do handle (invariante H5 de §4.2).
- CA3. Cancelamento explícito pela FFI e para `vault_join`: `op_cancel(op)` (OP1–OP3). Para as demais operações, passar `OpId` é extensão a confirmar na revisão (**Q-13**).

### 5.11 Gerador e TOTP

```rust
pub enum GenSpec {
    Password { length: u8, upper: bool, lower: bool, digits: bool, symbols: bool, avoid_ambiguous: bool },
    Passphrase { words: u8, separator: String, capitalize: bool, include_number: bool },
}
pub struct Generated { pub value: SecretBytes, pub entropy_bits: f32 }

pub struct Totp { pub code: SecretBytes, pub period_s: u32, pub remaining_s: u32 }

impl Engine {
    pub fn generate(&self, spec: GenSpec) -> Result<Generated, VaultError>;
    pub fn generate_entropy(&self, spec: GenSpec) -> Result<f32, VaultError>;   // sem gerar segredo
    pub fn totp_now(&self, h: VaultHandle, id: ItemId) -> Result<Totp, VaultError>;
}
```

Origem: H6, RF-10, plan.md §3.8, tarefa C-035.

- GN1. `length` em 8..=64 [H6]; nenhum conjunto marcado → `InvalidInput`. `words` em 3..=12 [C-005, provisório].
- GN2. Usa o CSPRNG do sistema; amostragem sem viés de módulo [C-005].
- GN3. A lista de palavras da frase-senha (fonte e licença) não está decidida: ver **Q-14**.
- GN4. `totp_now` em item sem `otp` → `NotFound`; `otp` malformado (URI ou parâmetros fora de RFC 6238) → `InvalidInput`. O código sai como `SecretBytes` [RS-07].
- Desvio: `generate` devolve `Result<Generated, _>` em vez de `SecretBytes` puro (D-06).

### 5.12 KDBX

```rust
pub struct KdbxCredentials { pub password: Option<SecretBytes>, pub key_file: Option<FileRef> }
pub struct ImportReport {
    pub imported_items: u32, pub imported_groups: u32, pub skipped: u32,
    pub warnings: Vec<ImportWarning>,
}
pub struct ImportWarning { pub code: ImportWarningCode, pub item: Option<ItemId> }   // sem títulos nem valores
pub struct ExportReport {
    pub exported_items: u32,
    pub exported_groups: u32,
    pub omitted: Vec<ItemId>,            // ex.: Passkey/Unknown (K6); só IDs
}

impl Engine {
    pub async fn kdbx_import(&self, h: VaultHandle, src: FileRef, creds: KdbxCredentials) -> Result<ImportReport, VaultError>;
    pub async fn kdbx_export(&self, h: VaultHandle, dst: FileRef, creds: KdbxCredentials) -> Result<ExportReport, VaultError>;
}
```

Origem: H7, H8, RF-11, ADR-006, plan.md §3.7 e §3.8, tarefa C-045.

- K1. O `.kdbx` é não confiável: limites de tamanho, profundidade e contagem antes de interpretar [RS-08]. KDBX fora de 3.1/4.x → `Unsupported`.
- K2. Credencial errada do `.kdbx` → `WrongKey` (sem distinguir fator) [H2 por analogia, C-005].
- K3. `ImportWarning` usa códigos estáveis e o `ItemId`, nunca título, campo ou valor [RS-07].
- K4. O export nunca é fonte de sync; guarda um baseline cifrado para a reimportação com diff de 3 vias [H8, ADR-006, plan.md §3.7]. O baseline fica na réplica local do dispositivo, não no endpoint [C-005].
- K5. `kdbx_export` com `password: None` e `key_file: None` → `InvalidInput` (nunca exportar sem proteção) [C-005].
- K6. Itens `Passkey`/`Unknown` (IS6) não têm mapeamento KDBX definido; tratamento no export está em **Q-21**. Até a decisão, o export os **omite** e lista os IDs em `ExportReport::omitted`, para a UI avisar; nada é omitido em silêncio (princípio 4 do doc principal) [C-005].
- K7. Parâmetros de KDF/cifra do arquivo exportado e a cifragem do baseline: TM L-14, decididos em C-040/C-042; o contrato não os expõe [C-005].
- Desvio: o rascunho usa `Unlock` para o `.kdbx`; aqui é `KdbxCredentials` (D-04).

### 5.13 Configuração do cofre

```rust
pub struct VaultSettings {               // = `meta.rec` config, format 9.5.1
    pub history_max: u16,                // chave 1
    pub gc_min_age_days: u16,            // chave 2 (padrão 90)
    pub hlc_max_skew_ms: u64,            // chave 3; PROVISÓRIO: padrão, faixa e escopo (cofre ou dispositivo) em sync Q-01
}
impl Engine {
    pub fn vault_settings(&self, h: VaultHandle) -> Result<VaultSettings, VaultError>;
    pub async fn vault_settings_set(&self, h: VaultHandle, s: VaultSettings) -> Result<(), VaultError>;
}
```

Origem: H4 ("últimas N, configurável"), RF-07 (`meta.rec` com config e `gc_horizon`), doc principal (GC padrão 90 dias), format 9.5.1. Faixas válidas: `history_max` 1..=100, `gc_min_age_days` 30..=3650, `hlc_max_skew_ms` a definir com sync Q-01 [C-005, provisório]. São configurações **do cofre** (sincronizadas), não do dispositivo, como recomenda sync Q-06 para N (poda divergente quebraria a convergência). `hlc_max_skew_ms` é **provisório** (format 9.5.1, sync Q-01).

### 5.14 Tipos auxiliares

Tipos citados nas assinaturas acima. Os marcados **pendente** têm forma provisória e são fechados na revisão do contrato junto com a tarefa indicada.

```rust
pub struct EndpointSummary {             // definido
    pub id: EndpointId,
    pub kind: EndpointKindSummary,       // Folder | WebDav
    pub location: String,                // caminho ou URL, sem userinfo (PR6); metadado local, não secreto (SEG-07)
    pub scope: Scope,
    pub priority: u8,
    pub mode: EndpointMode,
    pub has_credentials: bool,           // nunca a credencial (PR2)
}
pub enum EndpointKindSummary { Folder, WebDav }

pub enum UnlockKind { Password, PasswordAndKeyFile, RecoveryKey, LocalSlot }   // definido; só rótulo, sem bytes

pub enum LockReason { User, All, EngineShutdown, Fatal }                    // definido
// Fatal = o engine bloqueou o handle por erro interno (Internal) ou corrupção da réplica local.

pub enum OpKind { Join, Sync, KdbxImport, KdbxExport, AttachmentAdd, AttachmentExport }   // definido

#[non_exhaustive]
pub enum ImportWarningCode {             // PENDENTE: lista final na C-041 (mapeamento KDBX)
    UnsupportedField, AttachmentTooLarge, InvalidOtp, DuplicateId, UnknownGroup, TruncatedHistory,
}

pub struct EventStream;                  // PENDENTE (C-034): Stream<Item = Event> assíncrono por handle;
pub struct OpEventStream;                // idem por operação; no FFI, StreamSink (FRB: a confirmar)

pub struct Limits { /* campos e padrões em §10 */ }   // definido em §10; valores PROVISÓRIOS (Q-11)
```

- `EndpointSummary.location` repete o que a própria pessoa cadastrou; não sai em eventos nem erros (EV1, ER1).
- `ImportWarningCode`, `EventStream` e `OpEventStream` são **pendentes**: a semântica está fixada aqui (códigos estáveis sem payload secreto; um stream por handle/operação com buffer limitado), a forma concreta fecha na C-041/C-034.

---

## 6. Erros

```rust
#[non_exhaustive]
pub enum VaultError {
    WrongKey,        // credencial não desbloqueia (sem dizer qual fator)          [H2]
    Locked,          // handle bloqueado, desconhecido ou de outra instância        [plan.md]
    NotFound,        // perfil, réplica, item, grupo, anexo, campo, cofre no endpoint [plan.md]
    AlreadyExists,   // perfil já tem réplica (create/join)                          [C-005]
    AlreadyOpen,     // perfil já tem handle aberto                                  [C-005]
    InUse,           // data_dir já usado por outro Engine                           [C-005]
    InvalidInput,    // argumento fora de formato/faixa                              [C-005, RS-08]
    LimitExceeded,   // argumento de API ou arquivo escolhido pelo usuário acima de Limits [C-005, RS-08, format §8.4]
    Corrupt,         // dado decifrado/estrutural inválido, MAC de header inválido,
                     // limite excedido em dado do endpoint ou do cofre              [plan.md, format §8.4]
    Unsupported,     // versão de formato/KDBX desconhecida, operação não suportada  [plan.md]
    VaultMismatch,   // endpoint com vault_id diferente / endpoints divergentes      [C-005, ADR-004]
    Network,         // falha de transporte, timeout, TLS, 401/403                   [plan.md]
    Conflict,        // estado mudou desde a leitura (ex.: resolução obsoleta)        [plan.md]
    Io,              // falha de I/O local                                           [plan.md]
    Cancelled,       // operação cancelada                                           [plan.md]
    Internal,        // invariante interna violada (bug); nunca pânico               [C-005, RS-08]
}
// VaultError é Copy + Eq (sem payload), e serve direto em SyncState::Error.
```

Invariantes:
- ER1. Variantes **sem payload**. Nenhuma mensagem dinâmica, caminho, URL, nome de item, valor de campo, credencial, nem `source()` que possa carregar texto de bibliotecas de terceiros (ex.: erro de parser com trecho do XML) [RS-07, C-005].
- ER2. `Display` devolve um texto fixo e curto em inglês por variante, para diagnóstico; a UI traduz a partir da variante [C-005].
- ER3. Nenhum pânico atravessa a API: erro interno vira `Internal` [RS-08]. O `vault-ffi` ainda deve envolver chamadas com `catch_unwind` como defesa adicional (repositório do app).
- ER4. **Estabilidade:** o enum é "fechado e estável" no sentido de RF-09/ADR-007: as variantes existentes não mudam de significado nem são removidas dentro da série 0.x sem nova versão do contrato. Ele é marcado `#[non_exhaustive]` (como no rascunho do plan.md) para que adicionar variante não quebre consumidores Rust; no Dart, o mapeamento DEVE ter um caso `unknown` [D-01].
- ER5. Diagnóstico interno (para desenvolvimento) pode registrar contexto **não secreto** atrás de um nível de log desligado por padrão; nunca valores. Não há log para rede, analytics nem crash report [RS-07, regras do projeto].

---

## 7. O que NUNCA cruza a ponte Dart (`vault-ffi`)

Origem: ADR-007, H15, RF-19, doc principal "Fronteira Flutter-Rust", TM T-46/L-20. Lista normativa para o repositório do app (o core não pode verificá-la sozinho):

**Proposta de resolução da TM L-20, pendente de aprovação do usuário (D-11, Q-30).** O esboço de `vault-ffi` no documento principal (`vault_open(profile, unlock: Unlock) // Unlock::{Password, KeyFile, RawKey}`, l.435) contradiz a ADR-007, que é aceita e vence. Este contrato propõe fechar a contradição assim:
1. A chave do cofre (VK), em qualquer forma (bruta, "RawKey", `LocalSlotKey`), **NUNCA** cruza a ponte Dart, em nenhuma direção.
2. No engine, a chave bruta só existe atrás da feature `native-slot`, em duas funções próprias (`vault_key_for_local_slot`, `vault_open_raw_key`, §5.4); o tipo `Unlock` não tem variante de chave bruta (U4).
3. O `vault_open` exposto ao Dart recebe só `Unlock` (`Password`, `PasswordAndKeyFile`, `RecoveryKey`). O desbloqueio biométrico acontece inteiro na fronteira nativa (Kotlin/Swift → `vault-native` → engine), e o Dart recebe no máximo o número do `VaultHandle` (Q-05).
4. O CI do app prova a ausência (NS3). O doc principal precisa ser corrigido por quem tem permissão (D-02).
5. O item 1 (a VK nunca cruza a ponte Dart) é exigência da ADR-007 aceita e vale já. Os itens 2 e 3 (a forma: chave bruta fora de `Unlock`, funções próprias) são a parte pendente de aprovação.

| Nunca cruza | Por quê |
|---|---|
| VK, KEK, subchaves (`records`, `blob-names`, `header-mac`; rótulos provisórios, format QA-2) | material de chave nunca passa pela VM do Dart [ADR-007] |
| Chave bruta ("`Unlock::RawKey`" das fontes), `RawVaultKey` e qualquer bytes de VK | idem; não existe variante em `Unlock` nem wrapper em `vault-ffi` [U4, NS3] |
| `vault_key_for_local_slot`, `vault_open_raw_key`, `LocalSlotKey` | API restrita à fronteira nativa, atrás de `native-slot` [RF-19, NS3] |
| Valores de campo em eventos e em DTOs de conflito | eventos e conflitos só com identificadores [sync §7, EV1, C0] |
| Header, slots embrulhados, registros cifrados, endereços de blob | detalhe interno; não há função que os exponha [princípio 6 do doc principal] |
| Conteúdo de anexos como bytes | entra e sai por `FileRef` [A1] |
| `Engine` com adapters injetados | só testes [E3] |

O que **cruza**, com tratamento de segredo (`Uint8List` zerado com `fillRange` após uso, ADR-007):
- senha mestra, recovery key (digitada, e a recém-gerada em `vault_create`/`recovery_key_regenerate`, para exibição única), senha do `.kdbx`, credencial de endpoint, valor de `field_reveal`/`history_field_reveal`, senha gerada, código TOTP.

Limitação conhecida (ADR-007): para exibir, o Dart precisa de `String`, imutável e coletada pelo GC; por isso só se revela ao toque em "mostrar". Cópias feitas pelo codec do FRB ao serializar `Vec<u8>` → `Uint8List` **(FRB: a confirmar)** estão em SEG-05.

---

## 8. Mapeamento para Dart (orientação para `vault-ffi`)

Não normativo para o core; orienta o DTO do app. **(FRB: a confirmar para tudo nesta seção.)**

| Rust (engine) | Dart (via FRB) |
|---|---|
| `VaultHandle(u64)` | `int` (64 bits na VM nativa) ou classe opaca |
| IDs de 16 bytes | `Uint8List` (validar comprimento) |
| `SecretBytes` | `Uint8List` |
| enums com dados (`Unlock`, `FileRef`, `FieldInput`, `Event`, `GenSpec`) | classes seladas |
| `VaultError` | enum Dart + `unknown` |
| `async fn` | `Future` |
| `EventStream` | `Stream` via `StreamSink` |

`vault-ffi` reexpõe as funções de §5 exceto §5.4. Pode espelhar `Unlock` diretamente, porque ele não tem chave bruta [U4]. `ItemKind::Unknown(u32)` vira classe selada com o número.

---

## 9. Concorrência e determinismo

- CO1. Chamadas concorrentes no mesmo handle são seguras; escritas no mesmo handle são serializadas na ordem de chegada [C-005].
- CO2. `sync_now` concorrente no mesmo handle: a segunda chamada aguarda a primeira e devolve o resultado dela, ou roda logo após; nunca dois syncs simultâneos do mesmo cofre [C-005].
- CO3. Edição durante sync é permitida: a edição entra na réplica local como dirty e é considerada no merge [doc principal "Algoritmo de sync"].
- CO4. Mesmas entradas → mesmo estado de merge [RNF-07].

---

## 10. Limites (`Limits`)

Valores **provisórios** [RS-08, C-005]; os definitivos para dado externo (registro, CBOR, header, `.kdbx`) vêm de `format-v0.md`/`sync-v0.md` (Q-11).

| Limite | Padrão provisório |
|---|---|
| `max_field_bytes` | 64 KiB (`notes`: 1 MiB) |
| `max_fields_per_item` | 256 |
| `max_tags_per_item` / `max_tag_bytes` | 64 / 128 B |
| `max_title_bytes` | 1 KiB |
| `max_query_len` | 256 B |
| `max_page` | 1000 |
| `max_attachment_bytes` | 64 MiB |
| `max_kdbx_bytes` | 256 MiB |
| `max_key_file_bytes` | 1 MiB |
| `max_endpoints` | 8 |

---

## 11. Desvios em relação ao rascunho do plan.md §3.8 e ao doc principal

O plan.md diz que o contrato final é fechado nesta tarefa. Estes desvios precisam ser refletidos em `.spec/0.1.0/plan.md` (e, onde indicado, no vault) por quem tem permissão; este arquivo não altera aqueles.

| ID | Rascunho | Contrato v0 | Por quê |
|---|---|---|---|
| D-01 | RF-09/doc: enum "fechado"; plan.md: `#[non_exhaustive]` | `#[non_exhaustive]` + estabilidade semântica (ER4) + `unknown` no Dart | Concilia as duas fontes: conjunto estável sem quebrar consumidores ao crescer |
| D-02 | Esboço de `vault-ffi` no doc principal lista `Unlock::{Password, KeyFile, RawKey}` em `vault_open`. Onde: `Lockmesh/00 - Documento Principal.md` l.435 (esboço de `vault_open`) e l.460 (tabela de biometria, "via `Unlock::RawKey`") | Chave bruta nunca na ponte Dart; `vault-ffi` só com `Unlock` sem chave bruta | ADR-007 (aceita) vence: material de chave nunca passa pela VM do Dart. Proposta de resolução da TM L-20 (§7), **pendente de aprovação do usuário (Q-30)** |
| D-03 | Credenciais "entram no `Profile`" | `endpoint_credentials_set/clear`, só em memória; `Profile` sem credencial | `profiles()` e a persistência do perfil nunca podem conter credencial (RF-15) |
| D-04 | `kdbx_import/export(..., unlock: Unlock)` | `KdbxCredentials` | `RecoveryKey`/`RawKey` não se aplicam a `.kdbx`; tipo próprio elimina estados inválidos |
| D-05 | várias funções síncronas que gravam em disco (`item_save`, `item_trash`, ...) e `profile_upsert` | `async` | Escrevem na réplica local; não devem bloquear a thread de UI |
| D-06 | `generate(...) -> SecretBytes` | `Result<Generated{value, entropy_bits}>` + `generate_entropy` | H6 pede estimativa de entropia; `GenSpec` inválido precisa de erro |
| D-07 | `change_password(h, new: Unlock)` | `change_password(h, current: Option<Unlock>, new: NewPassword)` + `recovery_key_regenerate` | `new` só pode ser senha (+ key file); reautenticação (CP2) |
| D-08 | `VaultError` com 9 variantes | 16 variantes (§6) | Casos de create/join/limites/handles sem variante adequada |
| D-09 | `events(h) -> EventStream` | `Result<EventStream, VaultError>` | handle inválido precisa de erro |
| D-10 | sem grupos, anexos, histórico, dispositivos, configuração, `vault_info`, `lock_all`, `shutdown`, `profile_remove` | adicionados | exigidos por C-005, H4, H5, H10, RF-07, H2 |
| D-11 | `Unlock = ... \| RawKey(Secret)` em: `.spec/0.1.0/spec.md` l.111 (H15) e l.120 (RF-02); `.spec/0.1.0/plan.md` l.73 (§3.1) e l.147 (§3.8); `.spec/0.1.0/tasks.md` l.15 (C-005) e l.36 (C-038); `Lockmesh/00 - Documento Principal.md` l.435 e l.460. `spec/format-v0.md` (§4.3, §4.5) e `spec/threat-model.md` (A-07, S-12, Z-04, Z-07, ponto 6): textos **já alinhados ao D-11; revertem se a Q-30 for recusada** | `Unlock` sem `RawKey`; `#[cfg(feature = "native-slot")] vault_open_raw_key(profile, RawVaultKey)` | Variante num enum compartilhado ficaria visível a `vault-ffi` pela unificação de features e provavelmente seria espelhada pelo FRB **(FRB: a confirmar)**; função separada atrás da feature torna a exposição um ato explícito, verificável no CI (NS3a). A semântica de RF-02/H15 não muda. **Pendente de aprovação do usuário (Q-30)** |
| D-12 | plan.md §3.8: `EngineConfig` não citado; limite do HLC implícito | `hlc_max_skew_ms` em `VaultSettings` (config do cofre), provisório | Alinha com format 9.5.1 (chave 3 de `config`); valor e escopo em sync Q-01 |
| D-13 | `kdbx_export(...) -> Result<()>` | `Result<ExportReport>` | itens omitidos (K6) precisam ser informados |
| D-14 | plan.md §3.8: `vault_key_for_local_slot(...) -> Result<SecretBytes>` | `Result<LocalSlotKey { vault_id, key }>` | o nativo precisa associar o slot ao `vault_id` (NS6) sem chamada extra |
| D-15 | plan.md §3.8: `vault_create(...) -> Result<(VaultHandle, RecoveryKey)>` | `Result<Created { handle, recovery_key: SecretBytes }>` | tupla não mapeia bem na FFI (P9); recovery key é segredo comum (`SecretBytes`), sem tipo próprio |
| D-16 | plan.md §3.8: `profiles() -> Vec<Profile>` | `profiles() -> Vec<ProfileSummary>`; `Profile` só entra em `profile_upsert` | o resumo traz `has_credentials`, `vault_id` e `has_local_replica`, e nunca credencial (PR2) |
| D-17 | plan.md §3.8: `vault_join(profile, unlock)` | `vault_join(profile, unlock, op: Option<OpId>)` + `op_new`/`op_events`/`op_cancel` | `vault_join` não tem handle; precisa de canal próprio de progresso e cancelamento (§5.10) |
| D-18 | plan.md §3.8: "`Engine` ... recebe adapters por injeção" | E3: injeção de adapters (`BlobStore`) **só em testes**, atrás de feature interna não exposta aos apps; em produção o engine monta `FolderStore`/`WebDavStore` a partir dos perfis | Consumidores só enxergam a fachada (regra de dependência, plan §1); expor um port de transporte deixaria a UI injetar um `BlobStore` arbitrário, contornando PR6 e a validação do transporte |

---

## 12. Rastreabilidade

| Requisito / tarefa | Onde no contrato |
|---|---|
| H1 Criar cofre | §5.2 `vault_create`, `Created.recovery_key` |
| H2 Abrir e bloquear | §3.4 `Unlock`, §4.2, §5.2 `vault_open`, `vault_lock`, `lock_all` |
| H3 Trocar senha / recovery | §5.3 |
| H4 Itens | §5.5 (favoritar: Q-06), §5.6 mover, §5.13 histórico N |
| H5 Anexos | §5.7 |
| H6 Gerador e TOTP | §5.11 (lista de palavras: Q-14) |
| H7 Importar KDBX | §5.12 `kdbx_import` |
| H8 Exportar KDBX | §5.12 `kdbx_export` |
| H9 Sync | §5.9 `sync_now`, `SyncReport` |
| H10 Conflitos | §5.8, `HistorySummary.is_conflict_loser` |
| H11 Offline e failover | §5.1 `Endpoint`, §5.9 SY1 |
| H12 Cópias de conflito de terceiros | §5.9 `SyncReport.third_party_copies_merged` |
| H13 CLI | consome este contrato (C-036); sem `native-slot` (NS2) |
| H14 Conectar a cofre existente | §5.2 `vault_join` |
| H15 Slot biométrico local | §3.4 `RawVaultKey`, §5.4 `vault_key_for_local_slot`, `vault_open_raw_key` |
| TM L-20 / T-46 (VK pela VM do Dart) | §3.4 U4, §5.4 NS3/NS3a, §7 |
| TM L-10 (HTTP na LAN) | §5.1 PR6 (posição conservadora, pendente da ADR-013) |
| TM L-11 (perfis no dispositivo) | §5.1 PR6a, Q-16 |
| TM L-22 (validação de `FileRef`) | §3.3 F1–F6 |
| format 9.3 (exposição de `Passkey` e `kind` desconhecido) | §5.5 IS6 |
| sync §5.2 (`ClockSkew`) | §5.9 `ClockSkewInfo`, EV1a |
| sync §7 (conflitos só com identificadores) | §5.8 C0, §5.9 EV1 |
| RF-09 handles, eventos, erros | §4, §5.9, §6 |
| RF-14 perfis | §5.1 |
| RF-15 credenciais | §5.1 PR1–PR5, D-03 |
| RF-18 `vault_join` | §5.2 |
| RF-19 `native-slot` | §5.4, §7 |
| RS-07 sem segredos em Debug/erro/evento | §3.1, §5.9 EV1, §6 ER1 |
| RS-08 dado não confiável | P5, F3, §5.12 K1, §10 |
| C-034 engine local | §4, §5.1–§5.3, §5.5–§5.7, §5.13 |
| C-035 gerador/TOTP | §5.11 |
| C-038 recovery, chave bruta, `native-slot` | §3.4, §5.3, §5.4 |
| C-045 KDBX no engine | §5.12 |
| C-056 perfis, sondagem, failover | §5.1, §5.9 |
| C-057 conflitos e sync, `SyncStatus`/`ClockSkew` | §5.8, §5.9 |
| C-059 `vault_join` | §5.2, §5.10 (stream por operação) |

---

## 13. Questões em aberto

| ID | Questão | Recomendação | Dono / onde fecha |
|---|---|---|---|
| Q-01 | Se a implementação do engine precisar de tipo/função de `vault-crypto` ou `vault-format` diretamente (ex.: `calibrate`, parse de header na sondagem), a regra de dependência não permite | Expor o necessário via `vault-store`/`vault-sync`; se não der, propor ajuste da regra numa revisão do plan.md, nunca ignorar o check | Arquiteto + orquestrador, na C-034 |
| Q-02 | Normalização Unicode da senha antes do Argon2id. format §8.1 regra 8 não normaliza `tstr` do CBOR, e a format QA-6 cobre a entrada do KDF (combinação key file + senha) mas não a normalização Unicode; teclados de SOs diferentes podem gerar formas diferentes do mesmo texto (ex.: acentos em NFD) e a senha "certa" falharia noutro dispositivo | **Proposta pendente:** ADR-011 (status `proposto`), QA-6: `P = SHA-256(key_file) ‖ senha_NFC` (`P = senha_NFC` sem key file), NFC feita dentro do `vault-engine`. Aguarda o aceite do usuário; depois, vetor de teste em `spec/vectors/` (U5) | usuário (ADR-011) + C-006/C-020 + Segurança |
| Q-03 | Codificação textual da recovery key (alfabeto, grupos, checksum, tamanho) — format QA-7, TM L-13; proposta em ADR-011 QA-7 (status `proposto`) | Checksum na codificação permite `InvalidInput` em erro de digitação sem custo de KDF | C-006/C-020 + Segurança |
| Q-04 | Header não é registro CRDT: trocas de senha ou `recovery_key_regenerate` concorrentes (sync Q-14, TM L-09) | Seguir a recomendação de sync Q-14 e a proposta da ADR-012 §5 (status `proposto`): `header_epoch` monotônico (ADR-011 QA-3), epoch igual com bytes diferentes = conflito explícito; este contrato ganha então `Event::HeaderConflict` e uma função de resolução | C-007 + Segurança |
| Q-05 | Como o `VaultHandle` aberto por `vault_open_raw_key` na fronteira nativa chega ao Dart, e se `vault-ffi` e `vault-native` compartilham a mesma instância de `Engine` no `.so` | Uma instância global do `Engine` no `.so`, criada pela primeira ponte que inicializar; o nativo devolve só o número do handle ao Dart | repositório do app (A-*), com Arquiteto |
| Q-06 | "Favoritar" (H4) não existe no modelo nem em format 9.2 | Nova chave versionada `favorite: Versioned<bool>` no `ItemRecord` (format 9.2); registrada como format QA-16 | C-006 |
| Q-07 | Ciclos de grupos por movimentos concorrentes; não tratados em `sync-v0.md` | Regra determinística no `sync-v0.md` (ex.: no ciclo, o `parent` com menor HLC é ignorado na visão, sem escrita); registrada como sync Q-17 | C-007 |
| Q-08 | Grupos: format 9.4 permite vários níveis superiores (`parent = null`); filhos ao mandar grupo para a lixeira ou excluir (sync Q-09, ligada à ADR-012 proposto); mapeamento para a raiz única do KDBX | Vários níveis superiores aceitos (G5); lixeira em cascata; exclusão só de grupo vazio; raiz sintética no export KDBX | C-007 + C-041/C-042 |
| Q-09 | Endpoint de pasta no Android via SAF (árvore de documentos) não cabe em `FileRef` nem em caminho | Fora de 0.1.0 no app (usar WebDAV no mobile); reavaliar para 0.2.0 | orquestrador / repositório do app |
| Q-10 | Aposentar dispositivo perdido para destravar o GC de tombstones (`DeviceEntry.retired` existe em format 9.5; efeito em sync Q-11). A ADR-012 (proposto) acrescenta `gc_collected` e quarentena local do rebase, com evento de IDs sem valores, que este contrato ainda não expõe | Adicionar `device_retire(h, DeviceId)` e o evento/consulta da quarentena quando sync Q-11 e a ADR-012 fecharem | usuário (ADR-012) + C-007 |
| Q-11 | Limites definitivos (campos, registros, CBOR, `.kdbx`, anexos) — format QA-8, sync Q-16, TM L-17/L-19; valores propostos em ADR-011 QA-8 (proposto) | `Limits` do engine não pode ser mais permissivo que o formato | C-006 + Segurança |
| Q-12 | Força mínima da senha mestra na criação (TM L-12) | Rejeitar abaixo de um mínimo de entropia estimada (`InvalidInput`) ou só avisar na UI | Segurança + usuário |
| Q-13 | Cancelamento explícito pela fronteira FFI (o descarte de future do Rust não cruza o FRB de forma garantida) | Proposto `OpId`/`op_cancel` (§5.10), já usado por `vault_join`; estender `op: Option<OpId>` a `sync_now`, `kdbx_*` e `attachment_*` | Arquiteto, antes da C-034 (FRB: a confirmar) |
| Q-14 | Lista de palavras da frase-senha: qual (ex.: EFF), idioma e licença | Decidir com o usuário; é ativo embutido no binário, passa pela checagem de licença | usuário + Segurança, na C-035 |
| Q-15 | `SessionId` aparece no doc principal sem definição | Remover do doc principal ou definir; este contrato usa só `VaultHandle` | orquestrador (vault) |
| Q-16 | Persistência dos perfis em `data_dir` (TM L-11): em claro (URLs de NAS, nomes) ou cifrada com chave do chaveiro do SO | Em claro na 0.1.0 (sem credenciais), como em PR6a; registrar no modelo de ameaças | C-008 + Segurança |
| Q-17 | Nomes padrão dos campos de `Card`, `Identity` e `SshKey` não existem em format 9.2; tabela de proteção padrão (IS3) | Definir nomes reservados em format 9.2 (ex.: `card_number`, `card_cvv`, `ssh_private_key`) e completar IS3 com a Segurança | C-006 + Segurança |
| Q-18 | Identidade estável de entradas de histórico (para `HistoryEntryId`, `history_field_reveal` e `Resolution::TakeLoser`); format 9.6 só tem `at: Hlc`; sync Q-06 e ADR-012 (proposto) recomendam o dot | Fechar em sync Q-06 / ADR-012; o engine deriva `HistoryEntryId` da identidade escolhida | usuário (ADR-012) + C-006 + C-007 |
| Q-19 | H4 lista "(e `custom:*`)" ao lado dos tipos de item; RF-06 e o doc principal dizem tipos fixos + campos `custom:*` | Manter `ItemKind` fixo (leitura da RF-06) e corrigir a redação da H4 | orquestrador (`.spec/`) |
| Q-20 | Conversão bundle ↔ packed (RF-04) e escolha do layout da réplica local não têm caminho pela fachada; o CLI só enxerga o engine | Adicionar `vault_export_packed(h, dst: FileRef)` e `vault_import_packed(profile, src: FileRef, unlock)` numa revisão deste contrato quando `format-v0.md` fechar o packed | Arquiteto, após C-006 |
| Q-21 | `kdbx_export` de itens `Passkey` e de `kind` desconhecido | Omitir na 0.1.0 e informar a contagem (K6); ao implementar passkeys, mapear para o formato de passkey do KeePassXC | C-042 + usuário |
| Q-22 | `FieldChange::Remove` sem lápide de campo no formato não converge (sync Q-08) | Lápide de campo como valor versionado ausente (recomendação de sync Q-08) | C-006 + C-007 |
| Q-23 | Convergência da marca `conflict` e da marca "revisado" entre réplicas (sync Q-06/Q-07, ADR-012 proposto): uma terceira réplica pode não ver o conflito | Fechar em sync Q-06/Q-07 antes da C-057; `conflicts()` lê a marca do registro, não estado local | C-007 |
| Q-24 | Destino do valor remoto com HLC adiantado além do limite (aceitar, quarentena) — sync Q-01 | Aceitar e avisar (recomendação de sync Q-01); `ClockSkewInfo` já cobre esse caso | C-007 + Segurança |
| Q-25 | O `ItemRecord` não tem data de criação; a UI pode querer "criado em" | Chave nova opcional `created: Hlc` em format 9.2, ou derivar do HLC mais antigo do histórico; registrada como format QA-17 | C-006 |
| Q-26 | NS4: valor da janela curta entre o desbloqueio por fator do header e `vault_key_for_local_slot`, e a variante de `VaultError` devolvida quando a condição não é satisfeita | Sem recomendação de valor neste contrato; a variante deve não revelar há quanto tempo o handle foi aberto | Segurança (+ usuário para o valor, que afeta a UX de ativar biometria) |
| Q-27 | Como um objeto remoto com `env_version` desconhecido (SY3, format §11) é reportado sem interromper o sync dos demais registros (campo em `SyncReport`? evento?) | Contador em `SyncReport`, sem caminho nem ID se o ID não for verificável | Arquiteto, revisão deste contrato |
| Q-28 | Proteger `notes` por padrão em **todos** os tipos de item, não só em `SecureNote` (IS3). Afeta busca (IS2) e exibição | Nenhuma: decisão de produto | **usuário** (levantado pela Segurança) |
| Q-29 | Exigir reautenticação (fator do header) antes de `kdbx_export` (SEG-06) | Nenhuma: decisão de produto | **usuário** (levantado pela Segurança) |
| Q-30 | Aprovar D-11 (chave bruta fora de `Unlock`, só em `vault_open_raw_key`/`vault_key_for_local_slot` atrás de `native-slot`) e a proposta de resolução da TM L-20 (§7), e então corrigir o texto das fontes: RF-02 e H15 (`.spec/0.1.0/spec.md` l.120 e l.111), plan §3.1 e §3.8 (`.spec/0.1.0/plan.md` l.73 e l.147), tasks C-005 e C-038 (`.spec/0.1.0/tasks.md` l.15 e l.36) e Documento Principal l.435 e l.460. `spec/format-v0.md` §4.3/§4.5 e `spec/threat-model.md` (A-07, S-12, Z-04, Z-07, ponto 6) já foram alinhados ao D-11 e **dependem da mesma aprovação**: se a Q-30 for recusada, revertem junto com este contrato | Aprovar; o item 1 de §7 já é exigência da ADR-007 aceita | **usuário + orquestrador** |
| Q-31 | Se a ADR-013 (proposto) escolher a opção B (pin SPKI com TOFU), `Endpoint`/`Profile`/`EndpointSummary` ganham o pin e o contrato ganha confirmação e troca de pin | Aguardar a decisão da ADR-013; até lá, PR6 (opção A, só IP literal de loopback) | usuário (ADR-013), depois Arquiteto |

---

## 14. Pontos para a Segurança

| ID | Ponto |
|---|---|
| SEG-01 | `vault_key_for_local_slot` exporta a VK inteira (NS5). Incorporado conforme o parecer: handle aberto nesta sessão por senha, senha + key file ou recovery key (nunca por `vault_open_raw_key`) e dentro de janela curta (NS4). Falta fixar o valor da janela e o erro de recusa (Q-26) |
| SEG-02 | Slot biométrico sobrevive à troca de senha (NS7) e não há rotação de VK em 0.1.0: quem tem a VK (slot local comprometido) continua com acesso depois da troca. Rotação de VK exigiria recifrar tudo (TM L-15, R-04) |
| SEG-03 | Regra de reautenticação de `change_password` (CP2), em especial a exceção da sessão aberta por recovery key |
| SEG-04 | Senha antiga e recovery key antiga continuam abrindo cópias antigas do header (backups, histórico do endpoint, réplicas offline). Inerente a key slots; documentar no modelo de ameaças |
| SEG-05 | Cópias de segredos pelo codec do FRB (`Vec<u8>` → `Uint8List`) e pela VM do Dart; o core só controla o lado Rust |
| SEG-06 | `kdbx_export` e `attachment_export` gravam dados recuperáveis fora do cofre; avaliar reautenticação e aviso na UI. Reautenticação no `kdbx_export` levada ao usuário em Q-29 |
| SEG-07 | Metadados não protegidos em DTOs (título, username, URL, tags, nomes de anexo e de grupo) aparecem na VM do Dart e podem ir para logs da UI. Confirmar que é aceitável e que o app não os loga |
| SEG-08 | Proposta de resolução da TM L-20 (pendente de aprovação do usuário, Q-30): confirmar o desenho (chave bruta fora de `Unlock`, `vault_open_raw_key` atrás de `native-slot`, D-11) e a checagem de CI do app (NS3). A unificação de features no `.so` ainda torna as duas funções linkáveis a partir de `vault-ffi`; a garantia final é a ausência de wrapper, verificada no CI do app |
| SEG-09 | `Fd` passado ao core (F1): fechamento único e não reutilização, para não fechar descritor alheio |
| SEG-10 | Timing de `WrongKey`: falhas devem custar o mesmo KDF para não revelar qual fator falhou; `vault_open_raw_key` não passa por KDF (já é a VK), então seu timing é naturalmente diferente, o que é aceitável porque o caminho é escolhido pelo chamador |
| SEG-11 | Perfis em claro em `data_dir` (Q-16) |
| SEG-12 | Proteção padrão por tipo (IS3) e busca só em campos não protegidos (IS2). `notes` protegido em todos os tipos levado ao usuário em Q-28 |
| SEG-13 | Leituras síncronas (`items_query`, `item_get`, `field_reveal`) implicam manter o cofre decifrado em memória enquanto o handle está aberto (ao menos o índice; possivelmente todos os registros). Avaliar decifrar sob demanda os campos protegidos e manter só metadados não protegidos em memória, com `zeroize` em `vault_lock` |
| SEG-14 | PR6 proíbe `http://` também na LAN (TM L-10). **Pendente da ADR-013 (proposta)**: sem decisão, vale só IP literal de loopback (`127.0.0.0/8`, `::1`); `localhost` por nome, opção B (pin SPKI, que muda `Endpoint`/`Profile`) e redirect que rebaixa `https://` → `http://` (tema da C-055) em aberto lá |
| SEG-15 | Itens `Passkey`/`Unknown`: `field_reveal` bloqueado (IS6, item c) e omissão no export KDBX com aviso (K6). Confirmar que é a postura desejada |
| SEG-16 | `ClockSkew` (EV1a) só avisa: um dispositivo com relógio adiantado ou um registro forjado por quem tem a VK vence escritas honestas até o relógio alcançá-lo (sync §5.2, Q-24) |
| SEG-17 | `ConflictDetected` leva só `ItemId` e contagem; `FieldKey` (inclusive nomes `custom:*`, que podem ser descritivos) só sai por `conflicts()`. Confirmar que nomes de campo `custom:*` em DTOs são aceitáveis como metadado não protegido |
| SEG-18 | Senha sem normalização Unicode (U5, Q-02): risco de bloqueio entre plataformas, não de confidencialidade; mas muda o vetor de teste do KDF se for adotada depois |
