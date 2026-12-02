# Lockmesh: modelo de ameaças (v0)

| Campo | Valor |
|---|---|
| Documento | `spec/threat-model.md` |
| Versão | v0 (rascunho) |
| Cobre | `lockmesh-core` 0.1.0 (fases F0, F1, F3, F4) |
| Status | **rascunho**: parecer da Segurança incorporado e correções dos validadores aplicadas; validado (tarefa C-008): Segurança APROVADO COM RESSALVAS e Validador APROVADO; itens "proposto" dependem de Q-30 e das ADR-011/012/013 |
| Redação | Arquiteto |
| Validação de conteúdo | Segurança |
| Fontes | vault `Lockmesh/` (documento principal, seção "Escopo e modelo de ameaças"), ADR-003, ADR-004, ADR-005, ADR-006, ADR-007, ADR-010; `.spec/0.1.0/{spec,plan,tasks}.md`; **parecer da Segurança** sobre a v0 deste documento (origem das linhas de §5.10, de ADV-11 e das regras marcadas "parecer"). ADR-011, ADR-012 e ADR-013 estão com status **proposto**: aparecem só como **destino proposto** de lacunas, nunca como mitigação |

> **Regra de redação.** Toda mitigação abaixo cita a fonte de onde veio (ADR, requisito `RS-*`/`RF-*`/`H*` da `spec.md` 0.1.0, ou o documento principal). Onde as fontes não trazem mitigação, a linha diz **LACUNA** e aponta para a lista da seção 9. Nenhuma mitigação foi criada neste documento; propostas ficam para a Segurança (seção 10).
>
> Em caso de divergência, a ADR aceita vence e este arquivo deve ser corrigido.

**Convenções de ID:** `A-` ativo · `ADV-` adversário · `S-` superfície · `T-` ameaça · `R-` risco residual · `L-` lacuna · `Z-` item da checklist de zeroize.

**Status de uma ameaça:**
- **mitigada**: há mitigação nas fontes e uma tarefa que a implementa ou testa;
- **parcial**: a mitigação cobre só parte da ameaça; o resto vira risco residual ou lacuna;
- **residual**: aceita conscientemente nas fontes;
- **LACUNA**: as fontes não definem mitigação;
- **informativo**: registrada para rastreio; o risco depende de uma escolha ainda aberta e de condições pouco prováveis, sem mitigação própria exigida agora.

---

## 1. Escopo e premissas

O documento cobre o núcleo Rust (`lockmesh-core`) na versão 0.1.0: criptografia, formato, réplica local, merge, sync por pasta e WebDAV, import/export KDBX, `vault-engine` e `vault-cli`. Responsabilidades que são dos apps (auto-lock, clipboard, proteção de tela, ponte FFI) aparecem só quando a mitigação de uma ameaça depende delas, marcadas como **app**.

| ID | Premissa | Fonte |
|---|---|---|
| P-1 | O produto é de **uso individual**: o sync acontece só entre dispositivos da mesma pessoa. Todo dispositivo que conhece a Vault Key (VK) é tratado como confiável enquanto não estiver comprometido. | Doc principal, "Compartilhamento entre pessoas: fora do produto" (2026-12-01). A leitura "dispositivo com a VK = confiável" é inferência deste documento; **confirmar com a Segurança**. Consequência: como a VK não rotaciona (ADR-005), um dispositivo que **já conheceu** a VK continua tecnicamente capaz de decifrar e gravar no cofre mesmo depois de perdido ou aposentado; sob P-1 ele permanece "confiável" para o protocolo, e não há como revogá-lo (T-31, R-04). |
| P-2 | Todo endpoint (pasta, NAS, WebDAV, nuvem) é **não confiável**. | Doc principal, princípio 2; `spec.md` §4 |
| P-3 | Dados vindos de endpoint, `.kdbx`, CBOR, rede e FFI são **não confiáveis**. | RS-08 |
| P-4 | As primitivas da ADR-005 (Argon2id, XChaCha20-Poly1305, HKDF, HMAC, implementações RustCrypto) estão corretas quando usadas conforme a spec. | ADR-005; verificação em C-021 e C-022 |
| P-5 | SO, hardware e Keystore/Secure Enclave estão íntegros enquanto o dispositivo está bloqueado. | Doc principal (malware com root e canais laterais estão fora de escopo) |

---

## 2. Ativos

| ID | Ativo | Propriedade a proteger | Onde vive |
|---|---|---|---|
| A-01 | Senha mestra | Confidencialidade | Memória do processo, só durante a derivação |
| A-02 | Key file (opcional) | Confidencialidade | Arquivo do usuário; memória durante a derivação |
| A-03 | KEK (saída do Argon2id) | Confidencialidade | Memória, só durante wrap/unwrap do slot |
| A-04 | Vault Key (VK, 256 bits) | Confidencialidade | Embrulhada nos key slots do `header`; em claro só na memória de um handle aberto |
| A-05 | Subchaves HKDF (`k_records`, `k_blob-names` (nome proposto, format QA-2), `k_header_mac`) | Confidencialidade | Memória de um handle aberto |
| A-06 | Recovery key | Confidencialidade | Exibida uma única vez ao criar o cofre (H1); depois, com o usuário |
| A-07 | Cópia local da VK do slot biométrico (entregue ao core por `vault_open_raw_key` como `RawVaultKey`, nomes propostos (D-11; proposto, Q-30), feature `native-slot`; engine-api §3.4, §5.4) | Confidencialidade | Keystore/Secure Enclave do dispositivo (**app**); nunca no header nem no sync (ADR-005, H15) |
| A-08 | Conteúdo dos itens: campos (protegidos ou não), notas, segredos TOTP, chaves SSH, tags, títulos, URLs | Confidencialidade e integridade | Registros cifrados (`items/`, `groups/`); em claro só na memória |
| A-09 | Histórico de itens, incluindo senhas antigas e perdedores de conflito | Confidencialidade e integridade | Dentro do registro cifrado; transbordo para blob acima do limite |
| A-10 | Anexos | Confidencialidade e integridade | `blobs/` |
| A-11 | `meta.rec`: nome do cofre, config, registro de dispositivos, `gc_horizon`, campo reservado do checkpoint | Confidencialidade e integridade | Registro cifrado |
| A-12 | Credenciais de endpoint | Confidencialidade | Chaveiro do SO (**app**); em memória no core; nunca persistidas pelo core (RF-15) |
| A-13 | Perfis de cofre (lista de endpoints, URLs, caminhos, prioridades) | Confidencialidade (metadado) | Dispositivo, fora do cofre. Proposta do contrato do engine (PR6a, engine-api Q-16), não decidida: perfis **em claro** em `data_dir`, sem credenciais; legíveis por quem obtém o dispositivo bloqueado (ADV-03) |
| A-14 | Estado de sync local (`caminho → etag`, fila *dirty*, último sync) | Integridade | Réplica local (`vault-store`) |
| A-15 | Integridade e disponibilidade do cofre ("nunca perder dado silenciosamente") | Integridade e disponibilidade | Todas as réplicas |
| A-16 | Baseline do export KDBX (hash e cópia cifrada do estado exportado) | Confidencialidade e integridade | Ver L-14 |
| A-17 | Arquivos `.kdbx` importados e exportados | Confidencialidade | Fora do cofre, sob controle do usuário |
| A-18 | Cadeia de build: dependências, toolchain, tags do core | Integridade | crates.io, GitHub, CI |

---

## 3. Adversários

| ID | Adversário | Capacidades assumidas | Em escopo? | Fonte |
|---|---|---|---|---|
| ADV-01 | **Host de armazenamento curioso ou malicioso** (nuvem, NAS, servidor WebDAV, pasta sincronizada por terceiros) | Lê todos os arquivos e metadados (nomes, tamanhos, horários); altera, apaga, omite ou planta arquivos; serve versões antigas; responde com dados malformados ou gigantes | Sim | Doc principal, tabela de ameaças |
| ADV-02 | **Atacante na rede** | Passivo (observa) e ativo (MITM, DNS falso, endpoint falso) | Sim | Doc principal |
| ADV-03 | **Quem obtém um dispositivo perdido ou roubado, bloqueado** | Acesso ao disco, inclusive à réplica local e aos perfis | Sim | Doc principal |
| ADV-04 | **Atacante com cópia offline do cofre** (via host, backup, arquivo packed, dispositivo) | Força bruta offline no `header` | Sim | Doc principal |
| ADV-05 | **Autor de arquivo `.kdbx` malicioso** | Entrega um arquivo que o usuário importa | Sim | RS-08 (`.kdbx` não confiável) |
| ADV-06 | **Sincronizador de terceiros** (Syncthing, Dropbox) | Não é malicioso, mas cria cópias de conflito e grava fora do controle do Lockmesh; na prática, tem as capacidades de escrita de ADV-01 | Sim | Doc. Principal §Endpoints, sondagem e failover (tabela de transportes, l.362); H12 |
| ADV-07 | **Cadeia de suprimentos** | Dependência vulnerável ou comprometida | Sim, parcial | RS-13 |
| ADV-08 | **Ex-dispositivo ou quem conheceu uma credencial antiga** (senha antiga + `header` antigo, ou a VK) | Continua com acesso ao material de chave que já obteve | Não tratado pelas fontes (ver T-31) | Inferido da ADR-005 (troca de senha não muda a VK) |
| ADV-09 | Malware com root, ou dispositivo desbloqueado comprometido | Lê a memória do processo e o teclado | **Não** | Doc principal |
| ADV-10 | Canais laterais de hardware | — | **Não** | Doc principal |
| ADV-11 | **Outros apps sem root no mesmo aparelho** | Leem o clipboard; capturam ou gravam a tela; no Android, usam serviços de acessibilidade para ler a árvore de UI e eventos de teclado; não leem a memória do processo nem o armazenamento privado do app | Sim, parcial: mitigação é **app** (ver T-59) | Parecer da Segurança sobre a v0 deste documento (antes ponto 10.9) |

---

## 4. Superfícies de ataque

| ID | Superfície | Dados não confiáveis que entram | Crate |
|---|---|---|---|
| S-01 | `header` (lido **antes** do desbloqueio: magic, versão, `vault_id`, parâmetros KDF, key slots; o MAC só é verificável depois de obter a VK) | Todos os campos | `vault-format`, `vault-crypto` |
| S-02 | Envelopes de registro (`*.rec`, `meta.rec`) | `version`, `kind`, nonce, ciphertext | `vault-format` |
| S-03 | CBOR decifrado (inclusive `ext` e campos desconhecidos preservados) | Estrutura, profundidade, tamanhos | `vault-format`, `vault-core` |
| S-04 | Blobs (anexos, transbordo de histórico) | Conteúdo e nome (`<hmac>.blob`) | `vault-format`, `vault-store` |
| S-05 | Arquivo packed (índice + registros) | Índice, offsets, contagens | `vault-format` |
| S-06 | Listagem do endpoint (nomes de arquivo, ETags, XML de PROPFIND, mtime) | Nomes, contagem, ETags | `vault-store`, `vault-transport` |
| S-07 | Transporte WebDAV (HTTP + TLS) | Respostas HTTP, certificados | `vault-transport` |
| S-08 | Pasta local ou montada, incluindo cópias de conflito de terceiros | Arquivos plantados, renomes concorrentes | `vault-transport` |
| S-09 | Arquivo `.kdbx` de entrada (container, parâmetros KDF, compressão, XML) | Tudo | `vault-kdbx` |
| S-10 | Writer KDBX e baseline do export | `ext["kdbx.*"]` reemitido | `vault-kdbx` |
| S-11 | API `vault-engine` (`Unlock`, `FileRef`, `Profile`, `ItemEdit`, `Query`, handles) | Entradas vindas das UIs e da FFI | `vault-engine` |
| S-12 | API restrita `native-slot` (`vault_key_for_local_slot` e `vault_open_raw_key`/`RawVaultKey`, nomes propostos (D-11; proposto, Q-30)) | Bytes de chave | `vault-engine` (+ `vault-native` no app) |
| S-13 | Ponte FFI (`vault-ffi` com FRB; UniFFI para Kotlin/Swift) | DTOs, handles | **Fora do core** (`lockmesh-app`, ADR-010); o contrato nasce na C-005 |
| S-14 | Memória do processo (segredos decifrados) | — | Todos |
| S-15 | Saídas observáveis: logs, `Debug`/`Display`, mensagens de erro, eventos, panics | — | Todos |
| S-16 | Armazenamento local do dispositivo: réplica, estado de sync, perfis | Arquivos locais | `vault-store`; perfis: ver L-11 |
| S-17 | Relógio do sistema (entrada do HLC) | `wall_ms` local e de outros dispositivos | `vault-core` |
| S-18 | `vault-cli`: argumentos, variáveis de ambiente, stdin | Senhas e caminhos | `vault-cli` |
| S-19 | Cadeia de build: dependências, toolchain, CI, tags git | Código de terceiros | CI (C-003) |

---

## 5. Ameaças, mitigações e responsáveis

### 5.1 Confidencialidade diante do endpoint (ADV-01)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-01 | Host lê o conteúdo dos registros | S-02 | AEAD XChaCha20-Poly1305 com a subchave de registros derivada por HKDF da VK (ADR-005, RS-01, RS-02) | `vault-crypto`, `vault-format` | C-020, C-031, C-022 | mitigada |
| T-02 | Host infere o comprimento das senhas pelo tamanho do registro | S-02 | Padding do texto plano até um bucket de tamanho (ADR-005, RS-04). A tabela de buckets é fixada em `format-v0.md` (plan §3.1). | `vault-crypto` | C-006, C-020 | parcial: buckets ainda não definidos (L-01) |
| T-03 | Host infere conteúdo pelos nomes de arquivo | S-06 | Nome de arquivo = ID aleatório do registro (ADR-004, RS-05); sharding pelos 2 primeiros hex (Doc. Principal §Layout físico, l.262) | `vault-format`, `vault-store` | C-006, C-031 | mitigada |
| T-04 | Host identifica anexos conhecidos pelo hash do conteúdo | S-04 | Endereço do blob = `HMAC(k_blob-names, conteúdo)` (o `kname` das fontes; nome proposto, format QA-2), sem hash em claro (ADR-005, RS-05, H5) | `vault-crypto`, `vault-format` | C-020, C-031 | mitigada; igualdade de anexos dentro do cofre continua visível (R-01) |
| T-05 | Host aprende o tamanho dos anexos e do histórico transbordado | S-04 | **LACUNA**: as fontes definem padding só para o texto plano dos registros; não dizem se blobs recebem padding (L-02) | `vault-format` | C-006 | LACUNA |
| T-06 | Host observa metadados: quantidade de itens, grupos e blobs; horário e frequência das mudanças; quais IDs mudam; bucket de tamanho de cada registro | S-06 | Aceito no doc principal ("o host vê apenas quantidade e horário de mudanças") | — | — | residual (R-01) |
| T-07 | Rede ou host observa qual endpoint é usado e quando | S-07 | Aceito junto com T-06 | — | — | residual (R-01) |

### 5.2 Integridade do cofre diante do endpoint (ADV-01, ADV-06)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-08 | Host altera um registro (troca de bits, truncamento) | S-02 | Tag Poly1305 do AEAD; falha de autenticação vira `VaultError::Corrupt` (ADR-005, `VaultError` em plan §3.8); comparações de MAC/tag em tempo constante (RS-06) | `vault-crypto`, `vault-format` | C-020, C-031, C-032 | mitigada |
| T-09 | Host troca ou copia registros entre posições ou entre cofres (*cut-and-paste*) | S-02 | AAD = `vault_id ‖ record_id ‖ versão ‖ tipo` (ADR-005, RS-03) | `vault-crypto`, `vault-format` | C-006, C-020, C-031 | mitigada; o significado de "versão" no AAD está ambíguo (L-03) |
| T-10 | Host altera o `header` (parâmetros KDF, slots, `vault_id`) | S-01 | MAC do header com subchave HKDF (RF-01, RS-01); slots embrulhados com AEAD (plan §3.1). O MAC só é verificável **depois** do unwrap da VK, então parâmetros KDF e slots são consumidos antes de autenticados. | `vault-crypto`, `vault-format` | C-006, C-020, C-031 | parcial: falta definir o AAD do slot (L-04) e os limites aceitos para os parâmetros KDF (L-05) |
| T-11 | Host coloca parâmetros KDF extremos no `header` (memória ou iterações enormes para causar OOM/DoS; valores fracos) | S-01 | Limites genéricos de entrada não confiável (RS-08). Os valores iniciais da ADR-005 (m = 64 MiB, t ≥ 3, p = 1, salt de 32 B) não estão definidos como **mínimo e máximo aceitos na leitura**. A spec já exige checar `m_kib`, `t` e `p` contra mínimo e máximo **antes** de rodar o Argon2id (format §4.4); faltam os valores (format QA-8). | `vault-format`, `vault-crypto` | C-006, C-020, C-031 | parcial: valores em format QA-8 (L-05); destino proposto: ADR-011 |
| T-12 | Host substitui o cofre por outro (cofre errado ou cofre do atacante com o mesmo `vault_id`) | S-01, S-06 | Sondagem confere `vault_id` (ADR-004); o AAD amarra cada registro ao `vault_id` (RS-03); o slot do atacante não abre com a senha do usuário (resulta em `WrongKey`) | `vault-sync`, `vault-format` | C-056, C-059 | mitigada (resta negação de serviço) |
| T-13 | Host serve uma **versão antiga** de um registro (rollback por registro) a um dispositivo que já viu a mais nova. O AEAD aceita o ciphertext antigo, porque ele é autêntico. | S-02 | O merge ignora estado mais antigo; o dispositivo nunca regride (doc principal; RS-11; merge CRDT da ADR-003) | `vault-core`, `vault-sync` | C-030, C-050, C-058 (simulação de endpoint com estado antigo) | parcial: a propriedade "o merge domina a versão local" vale por construção só para valores versionados e `vv`; para `history`, tombstone e `ext` depende de sync Q-06, Q-09 e Q-12 (`sync-v0.md` §13, item 4), ainda abertas |
| T-14 | Host **omite** registros novos para um dispositivo que nunca os viu, ou entrega a um dispositivo novo (`vault_join`) um estado antigo mas consistente | S-06 | Checkpoint assinado (hash de `(id, vv)` com chave derivada da VK) **adiado para a F7**; a 0.1.0 só reserva o campo em `meta.rec` (doc principal, Questões em aberto; RF-07) | `vault-format` (reserva) | C-006 | residual (R-02) |
| T-15 | Host apaga um registro sem tombstone (o arquivo some do remoto) | S-06 | **LACUNA**: as fontes não definem o que uma réplica em dia faz quando um registro já sincronizado desaparece do endpoint (reenviar, alertar ou aceitar). Proposta não decidida em sync Q-11: reenviar a partir da versão local (destino proposto: ADR-012) | `vault-sync` | C-007, C-052 | LACUNA (L-06) |
| T-16 | Host omite registros para um dispositivo **atrasado** (último sync anterior ao `gc_horizon`). No rebase, esse dispositivo descarta itens locais já sincronizados que "não existem mais no remoto" (ADR-003), o que transforma omissão em exclusão local. | S-06 | Nenhuma mitigação específica nas fontes. O `gc_horizon` está em `meta.rec`, que é autenticado, mas o host pode servir um `meta.rec` autêntico com o horizonte avançado e esconder itens. Proposta não decidida em sync Q-11: o rebase só descarta itens listados numa evidência autenticada `gc_collected` em `meta.rec`; sem evidência, reenvia (destino proposto: ADR-012) | `vault-sync` | C-007, C-053 | LACUNA (L-07) |
| T-17 | Host ou sincronizador planta arquivos: registros forjados, nomes fora do padrão, falsas "cópias de conflito" | S-06, S-08 | Registros forjados falham no AEAD (T-08). Cópias de conflito de terceiros são fundidas no registro canônico e apagadas (Doc. Principal §Endpoints, sondagem e failover, tabela de transportes, l.362; H12). | `vault-transport` | C-054 | parcial: as fontes não definem a política para cópias que **falham na autenticação** (apagar, ignorar ou isolar) nem para nomes fora do padrão (L-08) |
| T-18 | Escrita perdida em corrida entre dispositivos | S-07, S-08 | Escrita condicional com If-Match no WebDAV; temporário + `rename` atômico + releitura na pasta; reenvio no sync seguinte, com correção eventual (doc principal, H9, plan §3.5 e §3.6) | `vault-transport`, `vault-sync` | C-052, C-054, C-055, C-058 | mitigada (janela residual: R-08) |
| T-19 | Escrita concorrente do `header` (por exemplo, troca de senha em dois dispositivos ao mesmo tempo) | S-01 | **LACUNA**: o `header` é um arquivo único fora do merge por registro; as fontes não definem escrita condicional nem merge de slots para ele | `vault-format`, `vault-sync` | C-006, C-007 | LACUNA (L-09) |

### 5.3 Correção do merge (A-15)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-20 | Dispositivo com relógio adiantado faz seus campos vencerem indefinidamente | S-17 | HLC com limite configurável de avanço + aviso e evento `ClockSkew` (ADR-003, RS-12, plan §3.3) | `vault-core`, `vault-engine` | C-030, C-057, C-058 | parcial: o limite protege só o HLC local; o valor padrão, a regra de avanço e o destino do valor remoto adiantado (que continua vencendo o LWW) estão em sync Q-01 (`sync-v0.md` §5.2), aberta |
| T-21 | Exclusão concorrente apaga uma edição | — | Regra "edição vence exclusão" (ADR-003, H10) | `vault-core` | C-050 | parcial: a regra aceita compara HLC, então uma edição **concorrente** com HLC menor (relógio atrasado) perde e é apagada; o merge de tombstones e o estado do item ressuscitado estão em sync Q-09 (`sync-v0.md` §8.2), aberta; destino proposto: ADR-012 |
| T-22 | Conflito descarta dados silenciosamente | — | Perdedor vai para `history` com a marca `conflict`; o item recebe o selo "revisar conflito"; perdedores nunca são podados antes da revisão (ADR-003, doc principal "Histórico") | `vault-core`, `vault-sync` | C-050 | parcial: a marca `conflict` só converge se viajar no registro com merge determinístico de `history`, o que depende de sync Q-06 (e da resolução em sync Q-07); hoje uma terceira réplica pode não ver o conflito (`sync-v0.md` §7); destino proposto: ADR-012 |
| T-23 | Réplicas divergem (merge não comutativo, não associativo ou não idempotente) | — | Teste de propriedade de convergência com N réplicas e ordens aleatórias (RF-12, critério da F4) | `vault-core` | C-051 | parcial: o teste só pode cobrir uma função de merge completa; o merge de `history`, tombstone e `ext` está em sync Q-06, Q-09 e Q-12, abertas (`sync-v0.md` §6, passo 5); destino proposto: ADR-012 (Q-06, Q-09) |
| T-24 | GC remove um tombstone que um dispositivo ainda não viu, e o item ressuscita | — | GC só depois de N dias (padrão 90) **e** de todos os dispositivos ativos terem visto; rebase para dispositivo atrasado (ADR-003) | `vault-sync` | C-053 | parcial: como provar que "todos os dispositivos ativos viram", o tipo e o avanço do `gc_horizon`, a referência de tempo dos 90 dias e os espelhos que perderam o GC estão em sync Q-11 (`sync-v0.md` §10.1, §14), aberta; ver também T-16 sobre o efeito colateral do rebase |

### 5.4 Rede (ADV-02)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-25 | MITM lê ou altera o tráfego WebDAV | S-07 | TLS obrigatório no WebDAV remoto via `rustls`, sem desligar a verificação de certificado (RS-10, C-055); AEAD de ponta a ponta mantém o conteúdo protegido mesmo se o TLS falhar (doc principal) | `vault-transport` | C-055 | parcial: as fontes não definem o que é "remoto"; não está claro se WebDAV em `http://` na LAN é permitido, caso em que as credenciais do endpoint trafegam em claro (L-10) |
| T-26 | Endpoint falso (DNS, LAN) se passa pelo endpoint do usuário | S-06, S-07 | Verificação de certificado (RS-10); conferência de `vault_id` (ADR-004); AEAD (T-08) | `vault-transport`, `vault-sync` | C-055, C-056 | parcial: "remoto" e `http://` na LAN não estão definidos (L-10; destino proposto: ADR-013); o `vault_id` da sondagem não autentica o endpoint antes do desbloqueio (`sync-v0.md` §12.7); a ação diante de `vault_id` divergente está em sync Q-15. Resta negação de serviço e T-14 |
| T-27 | Vazamento das credenciais de endpoint | S-11, S-15 | O core nunca as persiste nem as grava no cofre; recebe-as do app, que as tira do chaveiro do SO (RF-15, plan §3.5); nenhum segredo em log ou erro (RS-07) | `vault-engine`, `vault-transport` | C-005, C-055, C-056, C-037 | mitigada no core quanto a persistência e logs; persistência é **app**. Em trânsito e em memória, ver T-25/L-10 (sem TLS, TOFU, redirects) e Z-21/R-05 (cópias Basic/base64 no transporte) |

### 5.5 Dispositivo perdido e força bruta offline (ADV-03, ADV-04, ADV-08)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-28 | Força bruta offline da senha mestra a partir de uma cópia do `header` | S-01 | Argon2id com m = 64 MiB, t calibrado ≥ 3 (alvo ~1 s), p a definir, salt de 32 B; key file opcional (ADR-005, RS-01, H1) | `vault-crypto` | C-020, C-021 | mitigada para senhas razoáveis; senha fraca é R-03. As fontes não trazem requisito de força mínima nem de estimativa de força da senha mestra (L-12) |
| T-29 | Força bruta da recovery key | S-01 | **LACUNA**: entropia, codificação e tratamento (passa ou não por KDF) da recovery key não estão especificados | `vault-crypto` | C-006, C-020 | LACUNA (L-13) |
| T-30 | Leitura da réplica local de um dispositivo bloqueado | S-16 | Réplica local cifrada, no mesmo formato e com o mesmo KDF (doc principal, princípio 1); slot biométrico protegido pelo Keystore/Secure Enclave (ADR-005, **app**) | `vault-store` | C-033 | mitigada para o conteúdo; perfis e estado de sync ficam fora do cofre e, pela proposta de engine PR6a/Q-16 (não decidida), em claro: ADV-03 lê endpoints, URLs, caminhos, `vault_id` e `DeviceId` (L-11) |
| T-31 | Quem conheceu a VK, ou tem um `header` antigo e a senha antiga, continua decifrando o cofre depois da troca de senha ou da perda do dispositivo. A troca de senha só reescreve o slot e **não muda a VK** (ADR-005, H3), por decisão de projeto. Consequências explícitas: (1) a troca de senha ou a regeneração da recovery key **nunca** revoga o acesso de quem conheceu a senha antiga ou a recovery key antiga **e** tem acesso a qualquer cópia antiga do `header` (backup, histórico de versões do endpoint, réplica offline, pack antigo); (2) a troca de senha também **não** revoga um dispositivo perdido ou roubado que já tinha a VK (réplica desbloqueada, slot biométrico local, memória); (3) pela premissa P-1, todo dispositivo que conheceu a VK permanece confiável para o protocolo, sem mecanismo de revogação. | S-01, S-02 | **LACUNA**: as fontes não preveem rotação da VK nem revogação de dispositivo | `vault-crypto`, `vault-format`, `vault-engine` | — | LACUNA (L-15) / residual (R-04) |
| T-32 | Dispositivo deixado desbloqueado | S-14 | Auto-lock por cofre (**app**; doc principal, desktop `subs.rs`); `vault_lock` zera todo material de chave e segredo do handle (H2) | `vault-engine` | C-034 | parcial (o temporizador é do app) |
| T-33 | Exfiltração da cópia da VK do slot biométrico | S-12 | Slot só local, embrulhado pelo Keystore/Secure Enclave, nunca no header nem no sync (ADR-005, H15); entrega da VK só pela API restrita `native-slot`, nunca exposta à ponte Dart (RF-19, ADR-007) | `vault-engine` (+ app) | C-005, C-038 | mitigada no core; ver T-46 |

### 5.6 Exposição de segredos no processo (S-14, S-15)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-34 | Segredo aparece em log, `Debug`, `Display`, mensagem de erro, evento ou panic | S-15 | Proibição explícita (RS-07); sem pânico atravessando a API e sem `unwrap` em dado externo (RS-08); erros em enum fechado `VaultError` (ADR-007, RF-09); teste "segredo nunca aparece em Debug/log/erro" (C-037) | todos | C-037 | mitigada por teste |
| T-35 | Segredo continua na memória depois do uso ou do bloqueio | S-14 | `zeroize`/`secrecy`; `mlock` em melhor esforço (ADR-005, RS-06); o lock zera tudo do handle (H2); checklist da seção 8 | `vault-crypto`, `vault-engine` e demais | C-020, C-034, C-038 | parcial (R-05) |
| T-36 | Ataque de tempo na verificação de MAC ou tag | S-01, S-02 | Comparações em tempo constante (RS-06) | `vault-crypto` | C-020 | mitigada |
| T-37 | Reuso de nonce | S-02 | Nonce aleatório de 192 bits por cifragem; nunca reutilizar (ADR-005, RS-02) | `vault-crypto` | C-020, C-022 | mitigada; para o nonce, a fonte (CSPRNG a cada selagem) já está fixada em format §6.1. A fonte de aleatoriedade para VK, salt, `vault_id`, IDs e recovery key, e a falha fechada, estão em L-16 (format QA-15) |
| T-38 | Oráculo de erro revela qual fator falhou (senha ou key file) | S-11 | `WrongKey` sem distinguir o fator (H2) | `vault-engine`, `vault-crypto` | C-034 | mitigada |
| T-39 | UI ou FFI recebe segredos em massa | S-11, S-13 | DTOs de leitura sem segredo; `items_query` sem segredos; `item_get` com placeholder; segredos só por `field_reveal`, campo a campo (ADR-007, H4, plan §3.8) | `vault-engine` | C-005, C-034 | mitigada |

### 5.7 Entrada não confiável e parsing (ADV-01, ADV-05)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-40 | Registro, `header`, CBOR ou packed malformado ou gigante causa pânico, recursão profunda, OOM ou comportamento indefinido | S-01 a S-05 | Limites de tamanho, profundidade e contagem; sem `unwrap` em dado externo; sem pânico atravessando a API (RS-08); `unsafe` proibido por padrão (RS-09); fuzz de envelope, header, CBOR e packed (C-032) | `vault-format` | C-006, C-031, C-032 | parcial: os valores dos limites não estão definidos (L-17) |
| T-41 | Listagem maliciosa: XML de PROPFIND hostil, nomes com `..` ou separadores, nomes que não são IDs válidos, contagem enorme | S-06 | RS-08; `sync-v0.md` §13, item 6: nomes da listagem conferidos contra os padrões exatos de `format-v0.md` §10.1 antes de virar caminho local, e limites para a resposta de PROPFIND | `vault-store`, `vault-transport` | C-033, C-054, C-055 | parcial: valores dos limites e política exata em sync Q-16 (e Q-10) (L-18) |
| T-42 | `.kdbx` malicioso: container, parâmetros KDF extremos, bomba de compressão, XML hostil | S-09 | Parser isolado em `vault-kdbx` (ADR-006); entrada não confiável (RS-08); fuzz do parser e do writer KDBX (C-044) | `vault-kdbx` | C-041, C-044 | parcial: limites específicos para KDF e descompressão KDBX não estão definidos (L-19) |
| T-43 | Writer KDBX perde ou corrompe dados | S-10 | XML próprio que reemite `ext["kdbx.*"]`; round-trip byte a byte do XML lógico contra KeePassXC e KeePass 2; fuzz (ADR-006, C-042 a C-044) | `vault-kdbx` | C-040 a C-044 | mitigada por teste |
| T-44 | Dados de passthrough (`ext`, campos desconhecidos de versões futuras) carregam volume arbitrário ou conteúdo sensível não reconhecido | S-03, S-09 | Ficam dentro do registro cifrado (RS-03, RF-05) | `vault-format`, `vault-kdbx` | C-031, C-041 | parcial: sem limite de tamanho definido (L-17) |
| T-45 | Export KDBX grava um arquivo fora do cofre, protegido só pelo KDF e pela cifra do KDBX | S-10 | Export é snapshot, nunca fonte de sync (ADR-006) | `vault-kdbx` | C-042, C-045 | LACUNA: parâmetros de KDF/cifra do export e a cifragem do baseline não estão definidos (L-14); risco residual R-06 |

### 5.8 Fronteiras de API (S-11, S-12, S-13, S-18)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-46 | VK atravessa a VM do Dart | S-12, S-13 | Slot biométrico pela fronteira nativa Kotlin/Swift ↔ Rust; "material de chave nunca passa pela VM do Dart" (ADR-007); API `native-slot` nunca exposta à ponte Dart (RF-19) | `vault-engine` (+ app) | C-005, C-038 | parcial: **inconsistência nas fontes** (L-20). O esboço de `vault-ffi` no doc principal aceita `Unlock::RawKey` em `vault_open`, o que faria a VK passar pelo Dart. Há **proposta de resolução** no contrato do engine (`vault_open_raw_key`/`RawVaultKey`, engine-api U4, NS3, D-11), **pendente de aprovação do usuário** (engine-api Q-30); as fontes listadas em L-20 só podem ser corrigidas depois disso, por quem tem permissão. |
| T-47 | Uso de handle depois do lock, ou de um handle de outro cofre | S-11 | Handles opacos e independentes por cofre; bloquear um não afeta os outros; erro `Locked` (doc principal "Cofres múltiplos", H2, plan §3.8) | `vault-engine` | C-005, C-034 | mitigada |
| T-48 | Senha passada ao `vault-cli` por argumento de linha de comando ou variável de ambiente fica visível em `ps`, no histórico do shell ou em logs de CI | S-18 | **LACUNA**: as fontes não definem como o CLI recebe segredos | `vault-cli` | C-036 | LACUNA (L-21) |
| T-49 | `FileRef` (caminho ou descritor) aponta para um local inesperado | S-11 | Entrada da FFI é não confiável (regras do projeto). Proposta do contrato do engine (engine-api §3.3, F1–F6: posse única do `Fd`, caminho absoluto, limite de tamanho, `fstat` exigindo arquivo regular), ainda não aprovada | `vault-engine` | C-005 | parcial (L-22) |

### 5.9 Cadeia de suprimentos e implementação (ADV-07)

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-50 | Dependência vulnerável ou comprometida | S-19 | `cargo audit` e `cargo deny` no CI; dependência nova exige justificativa; atualização de crate criptográfico passa pela Segurança (RS-13, ADR-005, plan §2) | CI | C-003 | mitigada |
| T-51 | Tag git do core movida depois de publicada | S-19 | O `Cargo.lock` dos apps grava o commit exato (ADR-010) | apps | nenhuma tarefa no core; a verificação (CI dos apps conferir que o commit travado corresponde à tag publicada) cabe a tarefas dos repositórios dos apps, ainda não criadas | parcial: mitigação definida na ADR-010, sem tarefa que a implemente ou teste (L-29) |
| T-52 | `unsafe` introduz corrupção de memória | todos | `#![forbid(unsafe_code)]` onde possível; exceções documentadas e aprovadas pela Segurança (RS-09) | todos | todas as tarefas de código (RS-09) | mitigada |
| T-53 | Implementação de XChaCha20-Poly1305 diverge do esperado (não há RFC final; a auditoria NCC de 2020 talvez não tenha coberto a variante X) | — | Vetores cruzados com libsodium (ADR-005, RS-14); verificação do escopo da auditoria (C-021) | `vault-crypto` | C-021, C-022 | parcial (R-07) |
| T-54 | Violação da regra de dependência entre crates abre caminho para as UIs usarem detalhes internos (cripto, formato) | — | Script sobre `cargo metadata` no CI; nos apps, só `vault-engine` e `vault-tokens` são importados (doc principal, ADR-010, RNF-02) | CI | C-004 | mitigada |

### 5.10 Ameaças acrescentadas pelo parecer da Segurança e pela validação

Linhas vindas do parecer da Segurança sobre a v0 deste documento (T-55 a T-61) e da validação da C-008 (T-62, T-63). Seguem a mesma regra de redação: onde as fontes não trazem mitigação, a linha diz LACUNA ou aponta a questão aberta que a condiciona. Nenhuma decisão é tomada aqui.

| ID | Ameaça | Superfície | Mitigação (fonte) | Crate | Tarefa | Status |
|---|---|---|---|---|---|---|
| T-55 | `.kdbx` hostil (ADV-05) traz entradas com o **UUID de itens que já existem no cofre** (os IDs são iguais aos do KDBX, ADR-003/ADR-006, e ficam visíveis ao host nos nomes de arquivo, R-01) e com **datas de modificação no futuro**. Se o import transformar essas datas em HLC, ou se o merge do import for LWW, os valores do arquivo vencem e sobrescrevem os itens do usuário, e o resultado se propaga pelo sync. | S-09 | **LACUNA**: as fontes não definem como o import trata UUID já existente (novo ID, merge, diff de 3 vias) nem que relógio as escritas importadas recebem | `vault-kdbx`, `vault-engine` | C-041 (**bloqueada** até a decisão) | LACUNA (L-23); **decisão do usuário** |
| T-56 | **Rollback do `header` e ressurreição de slot.** O host serve um `header` antigo, autêntico (MAC válido), que ainda contém o slot da senha antiga ou da recovery key antiga. Um dispositivo que o adote, ou que o regrave em outro endpoint, traz de volta um slot que o usuário julgava revogado (agrava T-31). | S-01, S-06 | **LACUNA**: o `header` não tem `vv` nem contador; propagação e escrita concorrente estão em sync Q-14 (proposta de `header_epoch` registrada lá, não decidida; destino proposto: ADR-011 QA-3 e ADR-012). Mesmo se adotado, o `header_epoch` **não protege um dispositivo novo** (`vault_join`): sem epoch anterior para comparar, ele aceita o primeiro header que vê (TOFU do header), o que se liga a R-02; o ponto segue em aberto na ADR-012 | `vault-format`, `vault-sync` | C-006, C-007 | LACUNA (L-24; ver L-09) |
| T-57 | **DoS por muitos slots ou slots caros.** O host planta um `header` com muitos slots aplicáveis, cada um com `KdfParams` no teto aceito; a abertura tenta todos e roda N vezes o Argon2id antes de poder verificar o MAC. | S-01 | Limites `MAX_SLOTS` e teto de `KdfParams` (format §8.4, QA-8), ainda sem valores; proposta de no máximo 2 slots do mesmo `kind` registrada em format §4.3 como [QA-8] | `vault-format`, `vault-crypto` | C-006, C-031, C-032 | parcial: depende de format QA-8 (L-25) |
| T-58 | **`env_version` desconhecido suprime registros.** O host (ou um cliente de versão mais nova) grava no caminho de um registro conhecido um envelope com `env_version` que o leitor não conhece. Se o leitor o tratasse como objeto "a preservar", deixaria de ver o item, o propagaria a espelhos e não reenviaria a sua versão. | S-02, S-06 | Parecer da Segurança registrado: format §11 (nunca substitui registro local conhecido; `Unsupported`) e sync §13 item 7 (não é propagado a espelhos; o registro local continua sendo reenviado, o que interage com sync Q-16) | `vault-format`, `vault-sync` | C-031, C-052 | parcial: falta tarefa de teste e o alinhamento com a migração de `env_version` (L-30) |
| T-59 | **Outros apps no aparelho (ADV-11)** leem segredos copiados para o clipboard, capturam a tela com segredo revelado ou leem campos via serviço de acessibilidade (Android). | S-14, S-15 | Responsabilidade do **app**: limpeza e marcação sensível do clipboard, `FLAG_SECURE`/overlay no app switcher, revelação sob demanda (seção 7). No core: segredos só por `field_reveal`, campo a campo (T-39) | apps (+ `vault-engine`) | — | parcial (responsabilidade do app); acessibilidade Android sem mitigação nas fontes (R-10) |
| T-60 | **Oráculo de partição** (informativo). O embrulho da VK no slot usa um AEAD (format QA-4). A opção hoje proposta para a QA-4 (XChaCha20-Poly1305, ADR-011, status proposto) **não é *key-committing***. Um `header` forjado com um slot que se desembrulha sob várias chaves candidatas, somado a uma diferença observável entre os resultados de format §4.5 (falha no passo 3, desembrulho → `WrongKey`; sucesso no passo 3 e falha no passo 5, MAC → `Corrupt`), ou a um comportamento de sync diferente depois da abertura, permitiria testar mais de uma senha por tentativa. O custo do Argon2id por tentativa continua valendo. | S-01 | Nenhuma nas fontes; depende da escolha da QA-4 e de o resultado da abertura ser observável pelo atacante | `vault-crypto`, `vault-engine` | C-020 | informativo; ver format QA-4 |
| T-61 | **Truncamento do pack de backup.** Um arquivo packed (format §10.2) truncado ou com entradas omitidas do índice ainda pode ser lido objeto a objeto, porque cada objeto é autenticado isoladamente; a restauração resulta num cofre incompleto sem aviso. | S-05 | **LACUNA**: integridade do pack como um todo está em format QA-12 (destino proposto: ADR-011) | `vault-format` | C-031 | LACUNA (L-26) |
| T-62 | **Conteúdo dos blobs** (anexos, ativo A-10, e histórico transbordado, ativo A-09): o host lê o conteúdo, altera bytes ou troca um blob por outro. | S-04 | **LACUNA**: as fontes só definem o endereço `HMAC(k_blob-names, conteúdo)` (ADR-005; nome da subchave proposto, format QA-2); se o blob é cifrado, com que chave, com que AAD e se o HMAC é reconferido depois de decifrar estão em format QA-11 (destino proposto: ADR-011) | `vault-format`, `vault-crypto` | C-031 | LACUNA (L-27) |
| T-63 | **Reuso de dot** depois de restaurar a réplica local de um backup, clonar a réplica ou reinstalar sem `DeviceId` novo: o mesmo `(device, seq)` passa a identificar escritas diferentes; um conflito real fica coberto pelo `vv` e some (perdedor descartado sem marca), ou aparecem HLCs iguais com valores diferentes (ativo A-15). | S-16 | **LACUNA**: durabilidade de `seq` e regra de novo `DeviceId` após restauração estão em sync Q-04; HLCs iguais com valores diferentes em sync Q-05 | `vault-core`, `vault-store`, `vault-engine` | C-030, C-034, C-050 | LACUNA (L-28) |

---

## 6. Riscos residuais

| ID | Risco | Origem | Situação |
|---|---|---|---|
| R-01 | O host e a rede veem metadados: quantidade de itens, grupos e blobs; horário e frequência das mudanças; quais IDs mudam; bucket de tamanho de cada registro; anexos idênticos (deduplicação por HMAC). Os IDs de itens importados são iguais aos UUIDs do KDBX de origem (ADR-003, ADR-006), o que permite correlacioná-los com esse arquivo se o atacante também o tiver decifrado. | T-04, T-06, T-07 | Aceito no doc principal |
| R-02 | Na 0.1.0, o host pode omitir registros para quem nunca os viu e pode entregar estado antigo a um dispositivo novo (`vault_join`) | T-14, T-56 | Aceito até o checkpoint assinado (F7). Inclui o header: um dispositivo novo aceita o primeiro header que vê, mesmo com a proposta de `header_epoch` |
| R-03 | Senha mestra fraca continua vulnerável à força bruta, mesmo com Argon2id | T-28 | Inerente; ver L-12 |
| R-04 | Comprometimento da VK (ou de senha antiga + `header` antigo) é permanente para o cofre inteiro, porque a VK não rotaciona | T-31 | Consequência da ADR-005; ver L-15 |
| R-05 | Resíduos de memória fora do alcance do `zeroize`: swap, hibernação, core dumps, cópias feitas pelo alocador, `mlock` só em melhor esforço; cópias da credencial de endpoint montadas pelo transporte (cabeçalho HTTP Basic em base64, buffers do cliente HTTP e do TLS) que ficam fora do controle direto do core (Z-21); no app, `String` imutável do Dart para exibir (limitação aceita na ADR-007) e widgets de texto do desktop (**app**) | T-35 | Aceito; a janela é reduzida por zeroize, revelação sob demanda e auto-lock |
| R-06 | Depois de exportado, o `.kdbx` fica fora do controle do Lockmesh | T-45 | Inerente ao export |
| R-07 | XChaCha20-Poly1305 sem especificação final; dependência de interoperabilidade com libsodium | T-53 | Aceito na ADR-005 |
| R-08 | Em pasta sem CAS há janelas de escrita perdida, corrigidas só no sync seguinte | T-18 | Aceito ("eventualmente correto", doc principal) |
| R-09 | Negação de serviço pelo host (apagar tudo, recusar escrita): o host sempre pode negar o serviço | ADV-01 | Mitigado em disponibilidade pela réplica local completa, pelo modo offline e pelos espelhos (ADR-004) |
| R-10 | No Android, um serviço de acessibilidade instalado e habilitado pelo usuário pode ler a árvore de UI e o texto de campos revelados, e `FLAG_SECURE` não impede isso | T-59 | **Não aceito nas fontes**: registrado como candidato a risco residual; aceitar ou mitigar (ex.: detectar serviços ativos e avisar) é decisão da Segurança e do usuário |

---

## 7. Fora de escopo

**Fora do modelo** (decisão do doc principal):
- Malware com root, ou dispositivo desbloqueado comprometido. O projeto só reduz a janela de exposição com zeroize, limpeza do clipboard e auto-lock.
- Canais laterais de hardware.
- Compartilhamento de cofres entre pessoas: **fora do produto**. Por isso não existe modelo de múltiplos usuários, permissões ou revogação de terceiros.

**Fora da 0.1.0 do core** (cada item ganha análise própria quando entrar):
- Ponte FFI (`vault-ffi`/FRB) e ponte UniFFI: vivem no `lockmesh-app` (ADR-010). O app deve ter seu próprio modelo de ameaças ou uma seção nesta spec; o core só define o contrato (C-005).
- Autofill Android/iOS e a extensão iOS (que nunca roda Argon2, ADR-005).
- Transportes S3, SFTP e servidor próprio.
- KDBX "abrir direto" (experimental).
- Checkpoint anti-rollback assinado (F7); a 0.1.0 só reserva o campo.
- Passkeys (só `ItemKind::Passkey` reservado).
- Integração com navegador (não existe na v1).

**Responsabilidade dos apps** (listado para rastreio, não detalhado aqui; parte destes itens é a mitigação de T-59 contra ADV-11): temporizador de auto-lock, limpeza e marcação sensível do clipboard, `FLAG_SECURE` e overlay no app switcher, guarda das credenciais de endpoint no chaveiro do SO, slot biométrico no Keystore/Secure Enclave, zeragem de `Uint8List` com `fillRange` no Dart.

---

## 8. Checklist de zeroize

Os nomes concretos dos tipos (`Secret`, `SecretBytes`, `ZeroizingBytes` aparecem nos rascunhos) são fechados na C-005 e na C-020. "Zera" significa sobrescrever com `zeroize` ao sair de escopo ou no `vault_lock`, o que vier primeiro.

| ID | Segredo | Onde nasce | Quando deve ser zerado | Crate | Tarefa | OK |
|---|---|---|---|---|---|---|
| Z-01 | Senha mestra (`Unlock::Password`, `PasswordAndKeyFile`) | Entrada da API | Logo após a derivação da KEK | `vault-engine`, `vault-crypto` | C-020, C-034 | [ ] |
| Z-02 | Conteúdo do key file e buffers de leitura do `FileRef` | Leitura do arquivo | Logo após a derivação da KEK | `vault-crypto`, `vault-engine` | C-020 | [ ] |
| Z-03 | KEK | `Kdf::derive` | Logo após o wrap/unwrap do slot | `vault-crypto` | C-020 | [ ] |
| Z-04 | VK | Unwrap do slot, `vault_open_raw_key` (`RawVaultKey`; nomes propostos, D-11; proposto, Q-30) ou criação | No `vault_lock` ou no drop do handle | `vault-crypto`, `vault-engine` | C-020, C-034 | [ ] |
| Z-05 | Subchaves HKDF (`k_records`, `k_blob-names` (nome proposto, format QA-2), `k_header_mac`) | `Subkeys::from_vk` | No `vault_lock` ou no drop do handle | `vault-crypto` | C-020 | [ ] |
| Z-06 | Recovery key: geração, valor devolvido por `vault_create` e `Unlock::RecoveryKey` | Criação; entrada da API | Após o wrap/unwrap; o valor devolvido é zerado por quem chama depois de exibi-lo | `vault-crypto`, `vault-engine` | C-020, C-038 | [ ] |
| Z-07 | Cópia da VK em `vault_key_for_local_slot` (`LocalSlotKey`) e em `vault_open_raw_key` (`RawVaultKey`) (nomes propostos, D-11; proposto, Q-30) | API `native-slot`; entrada da API | Logo após a entrega ao nativo ou o desbloqueio | `vault-engine` | C-038 | [ ] |
| Z-08 | Texto plano decifrado de registros (buffers CBOR, inclusive padding) e texto plano antes de cifrar | `open`/`seal` | Logo após decodificar ou cifrar | `vault-crypto`, `vault-format` | C-020, C-031 | [ ] |
| Z-09 | Valores de campos em memória (`Secretable`, `protected`), entradas de histórico e perdedores de conflito | Decodificação do registro | No `vault_lock` ou no drop | `vault-core`, `vault-engine` | C-030, C-034 | [ ] |
| Z-10 | Conteúdo de anexos e de histórico transbordado, decifrado | Leitura de blob | Logo após a entrega ou o uso | `vault-format`, `vault-engine` | C-031, C-034 | [ ] |
| Z-11 | Cópias intermediárias no core do valor de `field_reveal` (o valor devolvido é zerado por quem chama) | `field_reveal` | Logo após a entrega | `vault-engine` | C-034 | [ ] |
| Z-12 | Senhas e frases geradas | `generate` | Cópias intermediárias logo após a entrega | `vault-engine` | C-035 | [ ] |
| Z-13 | Segredo TOTP | Campo `otp` | Logo após o cálculo | `vault-engine` | C-035 | [ ] |
| Z-14 | Credenciais de endpoint, **fora de `Profile`**: guardadas só em memória do `Engine` por `endpoint_credentials_set` (`engine-api-v0.md` §5.1, PR3, D-03) | Entrada da API (vinda do chaveiro do SO) | Em `endpoint_credentials_clear` e em `Engine::shutdown`; cópias usadas pela sessão de transporte ao fim do uso; nunca persistidas | `vault-engine`, `vault-transport` | C-005, C-055, C-056 | [ ] |
| Z-15 | Senha e key file do `.kdbx` e chaves derivadas do KDBX | `kdbx_import`/`kdbx_export` | Ao fim da operação | `vault-kdbx` | C-041, C-042 | [ ] |
| Z-16 | XML KDBX decifrado e buffers do writer | Import/export | Ao fim da operação | `vault-kdbx` | C-041, C-042 | [ ] |
| Z-17 | Texto plano do baseline do export | Export | Logo após cifrar ou comparar | `vault-kdbx` | C-042 | [ ] |
| Z-18 | Memória de trabalho do Argon2 (blocos) | `Kdf::derive` | **Verificar** se o crate `argon2` zera os blocos (e com qual feature) | `vault-crypto` | C-021 | [ ] |
| Z-19 | Estado interno das chaves em structs de AEAD, HKDF e HMAC | Uso das primitivas | **Verificar** o suporte a `zeroize` dos crates RustCrypto nas versões fixadas | `vault-crypto` | C-020, C-021 | [ ] |
| Z-20 | Buffer de **entrada do KDF** que combina senha e key file (ou hash do key file), cuja forma é format QA-6 | Montagem da entrada do Argon2id | Logo após a derivação da KEK | `vault-crypto` | C-020 | [ ] |
| Z-21 | Cópias da credencial de endpoint no transporte: cabeçalho `Authorization: Basic` (base64 de `usuário:senha`), strings intermediárias e buffers de requisição | `vault-transport` (WebDAV) | Logo após o envio de cada requisição; **verificar** o que o cliente HTTP escolhido permite zerar (o restante é R-05) | `vault-transport` | C-055 | [ ] |

**Verificações transversais:**
- [ ] Nenhum tipo que guarda segredo implementa `Debug`/`Display` revelando o valor (RS-07; C-037).
- [ ] Segredos não viram `String` nem são clonados sem necessidade dentro do core (a conversão para `String` só acontece na UI, ADR-007).
- [ ] Buffers que crescem (`Vec` realocado) podem deixar cópias não zeradas: verificar nos pontos Z-08, Z-10 e Z-16.
- [ ] `vault_lock` zera todo material de chave e todo segredo decifrado do handle, sem afetar outros handles (H2).
- [ ] Mensagens de erro e de panic não carregam segredo (RS-07, RS-08).
- [ ] `mlock` em melhor esforço onde a plataforma permitir (RS-06; plan §2).
- [ ] Eventos do `vault-engine` (`Locked`, `SyncStatus`, `ItemsChanged`, `ConflictDetected`, `ClockSkew`, `CredentialsRequired`, `Progress`, `Lagged`; engine-api §5.9) não carregam segredo (RS-07).

---

## 9. Lacunas

Pontos em que as fontes não definem mitigação ou deixam ambiguidade. Cada um precisa ser fechado no documento indicado ou decidido pela Segurança.

| ID | Lacuna | Ameaças | Destino sugerido |
|---|---|---|---|
| L-01 | Tabela de buckets de padding dos registros | T-02 | format QA-1 (C-006); destino proposto: ADR-011 |
| L-02 | Padding (ou não) de blobs: anexos e histórico transbordado | T-05 | format QA-11 (C-006) + Segurança; destino proposto: ADR-011 |
| L-03 | Significado de "versão" no AAD (`vault_id ‖ record_id ‖ versão ‖ tipo`): versão do formato ou do registro? | T-09, T-13 | format QA-9 (C-006); destino proposto: ADR-011 |
| L-04 | AAD e formato do wrap da VK em cada slot (o que amarra o slot ao `vault_id` e ao tipo de slot) | T-10 | format QA-4 (C-006); destino proposto: ADR-011 |
| L-05 | Faixas aceitas, na **leitura**, para os parâmetros KDF do `header` (m, t, p, tamanho do salt): piso contra rebaixamento e teto contra DoS; e se a troca de senha reaproveita os parâmetros do header ou recalibra. A exigência de checar antes do KDF já está em format §4.4; faltam os valores | T-10, T-11 | format QA-8 (C-006) + Segurança (C-021); destino proposto: ADR-011 |
| L-06 | Comportamento quando um registro já sincronizado some do endpoint sem tombstone. Proposta não decidida em sync Q-11: reenviar | T-15 | `sync-v0.md` Q-11 (C-007); destino proposto: ADR-012 |
| L-07 | Rebase de dispositivo atrasado transforma omissão do host em exclusão local; falta definir que evidência o rebase exige. Proposta não decidida em sync Q-11: evidência autenticada `gc_collected` em `meta.rec`, quarentena local e reenvio sem evidência | T-16 | `sync-v0.md` Q-11 (C-007) + Segurança; destino proposto: ADR-012 |
| L-08 | Política para cópias de conflito de terceiros e arquivos plantados que falham na autenticação ou têm nome fora do padrão | T-17 | `sync-v0.md` §13 item 6, Q-10 e Q-16 (C-007) |
| L-09 | Escrita concorrente do `header` (escrita condicional, merge de slots) | T-19 | `format-v0.md`/`sync-v0.md` Q-14 (C-006, C-007); destino proposto: ADR-011 (QA-3, `header_epoch`) e ADR-012 |
| L-10 | Definição de "remoto" em RS-10; WebDAV em `http://` na LAN é permitido? Também em aberto: (a) se a opção B da ADR-013 (pinning de SPKI com confirmação TOFU para NAS autoassinado) for escolhida, MITM no **primeiro uso** e usuário que confirma a impressão digital sem conferir; (b) **redirect** HTTP que rebaixa `https://` para `http://`; (c) **reenvio da credencial** quando um redirect aponta para outro host | T-25, T-26, T-27 | Segurança; contrato do `Profile` (C-005, PR6); destino proposto: ADR-013 |
| L-11 | Onde e como os perfis de cofre (endpoints, URLs, caminhos) e o estado de sync ficam no dispositivo; se esses metadados ficam em claro. Proposta do contrato do engine (PR6a, engine-api Q-16), não decidida: em claro em `data_dir`, sem credenciais, o que os expõe a quem obtém o dispositivo bloqueado (ADV-03) | T-30 | Contrato do engine (C-005, Q-16) + Segurança + app |
| L-12 | Requisito de força mínima ou estimativa de força da senha mestra na criação | T-28 | Segurança |
| L-13 | Recovery key: entropia, codificação e se passa por KDF | T-29 | format QA-7 (C-006) + Segurança; destino proposto: ADR-011 |
| L-14 | Export KDBX: parâmetros de KDF e cifra do arquivo gerado; com que chave e onde fica o baseline cifrado | T-45 | C-040/C-042 + Segurança |
| L-15 | Rotação da VK e revogação de dispositivo perdido ou comprometido | T-31 | Nova ADR (Arquiteto + Segurança) |
| L-16 | Fonte de aleatoriedade para VK, salt, `vault_id`, IDs, `DeviceId` e recovery key, e comportamento se o CSPRNG falhar. Para o **nonce** a fonte já está fixada: CSPRNG a cada selagem (format §6.1, ADR-005) | T-37 | format QA-15 (C-006) + Segurança; destino proposto: ADR-011 (seção Aleatoriedade) |
| L-17 | Valores concretos dos limites de tamanho, profundidade e contagem (registro, CBOR, `ext`, histórico, packed, header) | T-40, T-44 | format QA-8 (C-006); destino proposto: ADR-011 |
| L-18 | Validação de nomes e caminhos vindos da listagem do endpoint antes de virarem caminho local (ex.: travessia de diretório) e limites do XML de PROPFIND. A regra está em `sync-v0.md` §13 item 6; faltam valores e política | T-41 | `sync-v0.md` Q-10 e Q-16 (C-007) |
| L-19 | Limites para parâmetros KDF e descompressão de `.kdbx` importado | T-42 | C-040/C-041 + Segurança |
| L-20 | **Inconsistência:** o esboço de `vault-ffi` no doc principal aceita `Unlock::RawKey` em `vault_open` pela ponte Dart, contra a ADR-007 ("material de chave nunca passa pela VM do Dart") e a H15. Proposta de resolução no contrato do engine (U4, NS3, D-11), **pendente de aprovação do usuário (engine-api Q-30)**. **Fontes que ainda citam `Unlock::RawKey` e precisam ser corrigidas por quem tem permissão:** Documento Principal l.435 (esboço de `vault-ffi`) e l.460 (tabela "Integrações nativas mobile", Biometria); `.spec/0.1.0/plan.md` §3.1 e §3.8; `.spec/0.1.0/spec.md` RF-02 e H15; `.spec/0.1.0/tasks.md` C-005 e C-038 | T-46 | Contrato do engine/FFI (C-005); correção das fontes: orquestrador (vault e `.spec/`) |
| L-21 | Entrada de segredos no `vault-cli` (argv, ambiente, stdin, TTY) | T-48 | C-036 |
| L-22 | Validação de `FileRef` vindo das UIs ou da FFI | T-49 | C-005 (engine-api §3.3, F1–F6) |
| L-23 | Import de `.kdbx` com UUID já existente no cofre e datas futuras: novo ID, merge ou diff; que relógio as escritas importadas recebem | T-55 | **Decisão do usuário**; bloqueia C-041 |
| L-24 | Rollback do `header` e ressurreição de slot revogado (proposta de `header_epoch` em sync Q-14 e format §4.2, não decidida) | T-56 | `sync-v0.md` Q-14 + Segurança; destino proposto: ADR-011 (QA-3) e ADR-012 |
| L-25 | Valores de `MAX_SLOTS`, teto de `KdfParams` e proposta de no máximo 2 slots do mesmo `kind` | T-57 | `format-v0.md` QA-8 + Segurança; destino proposto: ADR-011 |
| L-26 | Integridade do pack como um todo (índice truncado, entradas omitidas) | T-61 | `format-v0.md` QA-12; destino proposto: ADR-011 |
| L-27 | Cifra, chave, AAD, padding e reconferência do HMAC dos blobs | T-62, T-05 | `format-v0.md` QA-11 + Segurança; destino proposto: ADR-011 |
| L-28 | Durabilidade de `seq`, novo `DeviceId` após restauração/clonagem/reinstalação, e HLCs iguais com valores diferentes | T-63 | `sync-v0.md` Q-04 e Q-05 (C-007) + Segurança |
| L-29 | Tarefa que verifique, no CI de cada app, que o commit travado no `Cargo.lock` corresponde à tag publicada do core | T-51 | Orquestrador: criar tarefa nos repositórios dos apps |
| L-30 | Tarefa de teste para a regra de `env_version` desconhecido (format §11 e sync §13 item 7), incluindo o caso de migração legítima | T-58 | Orquestrador (`.spec/` tasks) + sync Q-16 |

---

## 10. Pontos para a Segurança

1. **Confirmar a premissa P-1** (todo dispositivo que conhece a VK é confiável). Ela sustenta a ausência de autenticação por dispositivo nos registros.
2. **Rebase e omissão (T-16, L-07).** Com a regra atual da ADR-003, um host malicioso pode levar um dispositivo atrasado a descartar itens locais. Avaliar se isso é aceitável até a F7 ou se o `sync-v0.md` precisa de uma salvaguarda.
3. **VK fixa (T-31, L-15, R-04).** Com key slots, trocar a senha não protege contra quem já tem o `header` antigo e a senha antiga, nem contra um dispositivo perdido que já tinha a VK. Avaliar se a rotação da VK precisa de ADR antes da 0.1.0 ou se o risco é aceito e documentado para o usuário.
4. **Parâmetros KDF lidos antes da autenticação (T-10, T-11, L-05).** Definir piso e teto aceitos na leitura e se a troca de senha recalibra.
5. **HTTP na LAN (L-10).** Decidir se RS-10 proíbe WebDAV sem TLS também na LAN, já que as credenciais trafegariam em claro.
6. **L-20.** Proposta de resolução, pendente de aprovação do usuário (engine-api Q-30, SEG-08). Confirmar o desenho proposto no contrato do engine: não existe `Unlock::RawKey`; a chave bruta entra só por `vault_open_raw_key(profile, RawVaultKey)` e sai só por `vault_key_for_local_slot`, ambas atrás de `native-slot` e usadas só por `vault-native` (engine-api U4, NS3, D-11); e confirmar como o CI do app prova que nenhuma delas chega à ponte Dart (engine-api NS3).
7. **Itens "verificar" da checklist** (Z-18, Z-19, Z-21): comportamento de zeroize dos crates `argon2` e RustCrypto nas versões fixadas, e o que o cliente HTTP permite zerar das cópias da credencial Basic/base64.
8. **Recovery key e senha mestra (L-12, L-13):** parâmetros de entropia e eventual política de força.
9. **Outros apps sem root no mesmo dispositivo:** incluídos como ADV-11 / T-59 conforme o parecer (parcial, responsabilidade do app). Falta mitigação nas fontes para serviços de acessibilidade no Android.
10. **Ameaças da seção 5.10** (T-55 a T-63; T-62 e T-63 vieram da validação da C-008): T-55 depende de decisão do usuário e bloqueia C-041; T-56, T-57 e T-61 dependem de sync Q-14, format QA-8 e format QA-12; T-60 é informativa e depende da escolha de AEAD em format QA-4; T-62 depende de format QA-11; T-63 depende de sync Q-04 e Q-05.
