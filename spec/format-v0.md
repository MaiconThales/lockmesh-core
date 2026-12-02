# Lockmesh: formato do cofre, versão 0 (`format-v0`)

| Campo | Valor |
|---|---|
| Documento | `spec/format-v0.md` |
| Versão do formato | 0 (magic `LMV0`) |
| Status | **rascunho**: parecer da Segurança incorporado como propostas e correções dos validadores aplicadas; aguarda nova validação (tarefa C-006). As QA da seção 14 seguem abertas; a ADR-011 que as endereça está com status **proposto**. Os números e layouts marcados com **[L]** podem mudar até a tag `v0.1.0-alpha.1`; a partir dela, mudança incompatível exige nova versão de formato |
| Fontes | ADR-003, ADR-004, ADR-005, ADR-006 (aceitas); `00 - Documento Principal` (seções Formato do cofre, Criptografia, Layout físico, Sincronização e conflitos, Questões em aberto); `.spec/0.1.0/spec.md` e `plan.md`; parecer da Segurança: regras marcadas **[S]** (parecer registrado, ver 1.2) e, no resto, só como **proposta**. ADR-011 e ADR-012 (status **proposto**) são citadas como destino das QA, nunca como fonte normativa |
| Documentos irmãos | `spec/sync-v0.md` (semântica de HLC, dots, `vv`, merge, tombstones, GC, histórico e protocolo); `spec/threat-model.md` (modelo de ameaças) |
| Vetores de teste | `spec/vectors/` (publicados na tarefa C-022; ver seção 13) |

---

## 1. Escopo e convenções

Este documento define **como um cofre Lockmesh é representado em bytes**: header, key slots, envelope dos registros, AAD, padding, serialização CBOR, esquema dos registros e os dois layouts físicos (bundle e packed). Ele permite que terceiros leiam e gravem cofres a partir desta spec e dos vetores.

Fica **fora** deste documento (ver `sync-v0.md`): a semântica de merge, a ordem do HLC, a detecção de conflito por dots, a regra "edição vence exclusão", o GC de tombstones, o rebase, a política de histórico e o protocolo pull/push. Aqui só aparece a **codificação** dessas estruturas.

### 1.1 Palavras normativas

DEVE, NÃO DEVE, DEVERIA e PODE têm o sentido de MUST, MUST NOT, SHOULD e MAY da RFC 2119.

### 1.2 Origem de cada regra

Cada regra traz uma marca de origem:

| Marca | Significado |
|---|---|
| **[N]** | **Normativo e decidido**: vem de ADR aceita ou do Documento Principal (com a seção citada). Mudar exige nova ADR. |
| **[P]** | Vem do SDD aprovado da 0.1.0 (`spec.md`/`plan.md`), sem ADR própria. |
| **[L]** | **Layout definido por esta spec** (larguras, ordem, números de chave CBOR, nomes de arquivo). Não é decisão criptográfica. Rascunho até `v0.1.0-alpha.1`. |
| **[S]** | **Parecer da Segurança registrado**: regra vinda do parecer da Segurança sobre esta spec, registrada aqui sem ADR. Vale como rascunho; mudá-la exige novo parecer ou ADR. Não cobre propostas que o parecer deixa para decisão (essas ficam como [QA-n]). |
| **[QA-n]** | **Questão em aberto**: construção ainda não decidida por nenhuma ADR aceita. Ver seção 14. **Nenhuma implementação pode depender dela** até que seja decidida (por ADR ou por parecer da Segurança registrado). Quando o texto traz uma "opção recomendada", ela é **não normativa**. |

### 1.3 Convenções de bytes

- **[L]** Inteiros de largura fixa fora do CBOR são **big-endian** sem sinal (`u8`, `u16`, `u32`, `u64`).
- **[L]** `‖` é concatenação de bytes.
- **[L]** Hexadecimal em nomes de arquivo é **minúsculo**, sem separadores.
- Todo dado lido de arquivo, endpoint ou pacote é **não confiável** [P, RS-08]: o leitor DEVE validar tamanho, formato e versão antes de usar qualquer campo, e NÃO DEVE entrar em pânico nem alocar memória proporcional a um tamanho declarado antes de checá-lo contra os limites da seção 8.4.

---

## 2. Visão geral

```text
Senha mestra ─┐
Key file (opc)┴─► Argon2id ─► KEK ─┐
                                   ├─(desembrulha slot)─► Vault Key (VK, 256 bits)
Recovery key ──────────────────────┘                          │
Slot biométrico (só local, fora do header)                    │
   └── vault_open_raw_key (RawVaultKey; pula KDF e unwrap) ───┘
                                                              ▼
                                                            HKDF
                                          ┌───────────────────┼──────────────────┐
                                          ▼                   ▼                  ▼
                                    k_records           k_blob-names     k_header_mac
                                  (AEAD registros)  (HMAC de blobs)     (MAC do header)
```

Nota do diagrama: os nomes `vault_open_raw_key`/`RawVaultKey` (caminho da chave bruta, o "`Unlock::RawKey`" de RF-02/H15) são **proposta (engine-api D-11/Q-30, pendente de aprovação do usuário)**; `k_blob-names` é nome proposto (QA-2).

Um cofre é um conjunto de **objetos**:

| Objeto | Conteúdo | Cifrado? |
|---|---|---|
| `header` | magic, versão, `vault_id`, key slots (com parâmetros KDF), MAC | Não (autenticado por MAC) |
| `meta.rec` | nome, configuração, registro de dispositivos, `gc_horizon`, checkpoint (reservado) | Sim, envelope |
| `groups/<id>.rec` | um `GroupRecord` | Sim, envelope |
| `items/<aa>/<id>.rec` | um `ItemRecord` | Sim, envelope |
| `blobs/<hmac>.blob` | anexo imutável (e transbordo de histórico) | Ver QA-11 |

Os mesmos objetos, byte a byte, existem nos dois layouts físicos (seção 10): **bundle** (diretório, layout de rede) e **packed** (arquivo único, uso local e backup) [N, ADR-004].

---

## 3. Identificadores

| Identificador | Codificação | Origem |
|---|---|---|
| `ItemId`, `GroupId` | 16 bytes aleatórios (UUIDv4); idênticos byte a byte ao UUID do KDBX | [N, ADR-003, ADR-006] |
| `AttachmentId` | 16 bytes aleatórios | [L] |
| `vault_id` | 16 bytes aleatórios gerados na criação do cofre, nunca alterados | [L] (largura); existência [N, ADR-004/005] |
| `DeviceId` | cadeia de bytes; largura e geração definidas em `sync-v0.md`. Até a decisão, limite **provisório** de ≤ 32 bytes (o mesmo validado pelo contrato do engine). *Proposta, não decidida:* largura fixa de **16 bytes** aleatórios, igual em format, sync (Q-02) e engine-api (§3.2) | QA-14 |
| `BlobId` | saída de `HMAC(k_blob-names, conteúdo)` | [N, ADR-005]; algoritmo e largura: QA-10 |

- **[L]** IDs gerados pelo Lockmesh (`ItemId`, `GroupId`) DEVEM ser UUIDv4 (122 bits do CSPRNG). UUIDv7 e qualquer outro esquema com componente de tempo NÃO DEVEM ser usados, nem para esses nem para os demais IDs aleatórios desta tabela (`AttachmentId`, `vault_id`): o ID aparece em claro (nome de arquivo, header) e vazaria ao host o horário de criação. IDs vindos de KDBX são aceitos como estão (podem não ser v4; ver threat-model R-01 e T-55).
- **[L]** O leitor DEVE rejeitar `ItemId`/`GroupId`/`vault_id` com largura diferente de 16 bytes.
- **[L]** O ID nulo (16 bytes `0x00`) é reservado (seção 6.2) e NÃO DEVE ser usado como `ItemId` ou `GroupId`.

---

## 4. Header

### 4.1 Layout

O `header` é o único objeto não cifrado. Ele é lido antes do desbloqueio, inclusive pela sondagem de endpoints, que confere `vault_id` [N, ADR-004].

**[L]** Layout:

| Offset | Tamanho | Campo | Valor |
|---|---|---|---|
| 0 | 4 | `magic` | ASCII `LMV0` (`4C 4D 56 30`) [P, plan §3.2] |
| 4 | 2 | `format_version` | `u16` = `0` |
| 6 | 4 | `body_len` | `u32`, tamanho de `body` em bytes |
| 10 | `body_len` | `body` | mapa CBOR determinístico (seção 4.2) |
| 10 + `body_len` | `M` | `mac` | tag do MAC do header; `M` e algoritmo: QA-3 |

- O arquivo DEVE terminar exatamente após `mac`. Bytes sobrando ou faltando → corrompido.
- `body_len` DEVE ser ≤ `MAX_HEADER_BODY` (seção 8.4) **antes** de qualquer leitura do corpo.
- `magic` diferente → não é um cofre Lockmesh.
- `format_version` maior que a suportada → o leitor DEVE recusar com erro de "não suportado" e NÃO DEVE gravar no cofre.

### 4.2 Corpo do header

**[L]** Mapa CBOR com chaves inteiras:

| Chave | Nome | Tipo CBOR | Obrigatório | Notas |
|---|---|---|---|---|
| 1 | `vault_id` | bstr (16) | sim | |
| 2 | `slots` | array de `KeySlot` (4.3) | sim | ao menos 1 slot de senha |
| 3 | `header_epoch` | uint | **proposta, não decidida** [QA-3] | contador monotônico coberto pelo MAC, incrementado a cada reescrita do header (troca de senha, slot novo ou removido, recalibração). Só é confiável depois de verificar o MAC. Semântica entre dispositivos: sync Q-14. Até a decisão, a chave 3 continua reservada e NÃO DEVE ser emitida |
| 4–63 | reservadas | | | para versões futuras desta spec |
| outras | desconhecidas | qualquer | | DEVEM ser preservadas (seção 8.3) e são cobertas pelo MAC |

### 4.3 Key slots

Um key slot embrulha a mesma VK por um método de desbloqueio. Trocar a senha reescreve só o slot e o MAC, **sem recifrar registros** [N, ADR-005].

Tipos de slot **no header** [N, ADR-005; P, RF-02]:

| `kind` | Slot | Origem |
|---|---|---|
| 0 | reservado (inválido) | [L] |
| 1 | senha (com key file opcional) | [N] |
| 2 | recovery key | [N] |
| outro | desconhecido: preservar, não usar | [L] |

O **slot biométrico NÃO é um slot do header**. Ele existe só no dispositivo: o app guarda a VK embrulhada pelo Keystore/Secure Enclave e a devolve ao core pelo caminho de chave bruta, o "`Unlock::RawKey`" de RF-02/H15. No contrato do engine, esse caminho é `vault_open_raw_key` (tipo `RawVaultKey`, feature `native-slot`; engine-api §3.4 e §5.4): **proposta (engine-api D-11/Q-30, pendente de aprovação do usuário)**. Caminho de abertura em §4.5. Um header que contenha um slot biométrico é um erro de implementação; nenhum `kind` é atribuído a ele [N, ADR-005, ADR-007].

**[L]** `KeySlot` é um mapa CBOR:

| Chave | Nome | Tipo | Notas |
|---|---|---|---|
| 1 | `kind` | uint | tabela acima |
| 2 | `kdf` | `KdfParams` (4.4) | obrigatório em `kind = 1`; em `kind = 2`, ver QA-7 |
| 3 | `wrap_nonce` | bstr | largura conforme o AEAD do embrulho (QA-4) |
| 4 | `wrapped_vk` | bstr | VK cifrada + tag (QA-4) |
| 5 | `keyfile` | bool | indica se o slot exige key file; existência do campo: QA-6 |
| outras | desconhecidas | | preservar |

- **[L]** Pode haver mais de um slot do mesmo `kind` (por exemplo, durante uma troca de senha interrompida). A ordem do array é a ordem de tentativa.
- **[QA-8]** *Proposta do parecer da Segurança, não decidida:* o leitor aceita **no máximo 2 slots do mesmo `kind`** e trata header com mais como corrompido, para limitar o custo de abertura (até 2 execuções do Argon2id por fator) contra header plantado com muitos slots caros (threat-model T-57). Fica ligada aos valores de `MAX_SLOTS` e do teto de `KdfParams` na QA-8.
- **[P, plan §3.1]** O embrulho usa um AEAD; o algoritmo, o nonce e o AAD do embrulho são QA-4.
- Falha ao desembrulhar com todos os slots aplicáveis DEVE resultar no mesmo erro (`WrongKey`), sem distinguir qual fator (senha ou key file) falhou [P, H2].

### 4.4 Parâmetros do KDF

**[N, ADR-005]** KDF = **Argon2id**, calibrado por dispositivo. Valores iniciais: `m` = 64 MiB, `t` ≥ 3 (alvo ~1 s no dispositivo mais fraco), `p` = 1 (a confirmar na tarefa C-021), salt de **32 bytes aleatórios guardado no header**.

**[L]** `KdfParams` é um mapa CBOR. Todos os parâmetros ficam **no arquivo**, para que a decisão da C-021 sobre `p` e futuras recalibrações não mudem o formato:

| Chave | Nome | Tipo | Notas |
|---|---|---|---|
| 1 | `alg` | uint | `1` = Argon2id. Outros valores → não suportado |
| 2 | `version` | uint | versão do Argon2 (QA-5) |
| 3 | `m_kib` | uint | memória em KiB (64 MiB = `65536`) |
| 4 | `t` | uint | iterações |
| 5 | `p` | uint | paralelismo (lanes) |
| 6 | `salt` | bstr (32) | [N] 32 bytes |

- Os parâmetros do KDF são lidos **antes** de o MAC do header poder ser verificado (a chave do MAC deriva da VK). Por isso o leitor DEVE checar `m_kib`, `t` e `p` contra limites mínimos e máximos **antes** de rodar o Argon2id (proteção contra negação de serviço e contra rebaixamento). Os valores dos limites são QA-8.
- O tamanho da saída do Argon2id e **como** o key file é lido e combinado com a senha são QA-6. A **ordem** (o key file entra antes do KDF, junto com a senha) vem do diagrama do Documento Principal §Criptografia (ver §7).
- **[QA-8]** *Proposta do parecer da Segurança, não decidida:* toda escrita de slot (criação, troca de senha, regeneração de recovery) **recalibra** o Argon2id no dispositivo que escreve, respeitando o piso da QA-8, e **nunca copia** os `KdfParams` lidos do header (que são dados não autenticados no momento da leitura).
- O texto de RF-01 coloca "parâmetros KDF" no header e o `plan.md` (§3.1) coloca-os no slot. Esta spec os põe **dentro do slot**, que está no header; as duas leituras são satisfeitas. Ver QA-7 para o slot de recovery.

### 4.5 MAC do header

- **[N, ADR-005]** O header é autenticado por um MAC com chave `k_header_mac`, derivada da VK por HKDF.
- **[L]** A entrada do MAC é `header[0 .. 10 + body_len]`, isto é, `magic ‖ format_version ‖ body_len ‖ body`, incluindo campos desconhecidos.
- **[P, RS-06]** A comparação da tag DEVE ser em tempo constante.
- Algoritmo e tamanho da tag: QA-3.
- **[L]** Ordem de processamento na abertura: (1) validar layout e limites; (2) validar `KdfParams`; (3) derivar e desembrulhar a VK; (4) derivar `k_header_mac`; (5) verificar o MAC. Falha em (3) → `WrongKey`. Sucesso em (3) e falha em (5) → header corrompido ou adulterado (`Corrupt`); o cofre NÃO DEVE ser aberto.
- **[L]** A VK desembrulhada DEVE ser zerada se a verificação do MAC falhar.
- **[L] Caminho da chave bruta** (`vault_open_raw_key`, tipo `RawVaultKey`, feature `native-slot`; engine-api §3.4 U2 e §5.4). A VK chega pronta do slot biométrico local, então as etapas de KDF e desembrulho **não** são executadas. Ordem: (1) validar layout e limites do header; (2) conferir que a chave tem exatamente 32 bytes (senão `InvalidInput`, antes de qualquer operação criptográfica); (3) derivar `k_header_mac` da chave recebida; (4) verificar o MAC do header em tempo constante. Falha em (4) → `WrongKey` (não `Corrupt`), porque não há slot desembrulhado que prove que a chave é a certa; a chave recebida e as subchaves derivadas DEVEM ser zeradas. Os `KdfParams` não são usados nesse caminho, mas o header continua sujeito à validação de (1). Nenhum slot é gravado no header por esse caminho [N, ADR-005; P, H15].

---

## 5. Hierarquia de chaves

| Chave | Como nasce | Uso | Origem |
|---|---|---|---|
| VK | 256 bits do CSPRNG do SO, na criação do cofre; nunca muda com troca de senha | raiz de todas as subchaves | [N, ADR-005] |
| KEK | Argon2id(senha [+ key file], `KdfParams`) | desembrulha o slot de senha | [N, ADR-005] Argon2id; key file antes do KDF [N, Documento Principal §Criptografia (diagrama)]; como combinar: QA-6 |
| chave do slot de recovery | derivada da recovery key | desembrulha o slot de recovery | [N] existência; derivação e formato da recovery key: QA-7 |
| `k_records` | HKDF(VK, rótulo `records`) | AEAD dos registros | [N] HKDF; rótulo [P, plan §3.1] |
| `k_blob-names` | HKDF(VK, rótulo `blob-names`) | HMAC que nomeia blobs (o `kname` da ADR-005 e do Documento Principal) | [N] HKDF; rótulo: **proposto** (QA-2); o `plan.md` §3.1 usa `names` |
| `k_header_mac` | HKDF(VK, rótulo `header-mac`) | MAC do header | [N] HKDF; rótulo [P, plan §3.1] |

- A função de hash do HKDF, o salt e os bytes exatos do parâmetro `info` (incluindo se `vault_id` entra no `info`) são **QA-2**. Os rótulos acima não devem ser lidos como a string final de `info` até a QA-2 ser fechada.
- **Renomeação proposta:** `k_blob-names`/`blob-names` é uma renomeação **proposta** (parecer da Segurança; QA-2, ADR-011 com status proposto). Ela **diverge** do `plan.md` §3.1, que usa `names` (`k_names`). Até a QA-2 ser decidida, a fonte aprovada continua sendo o `plan.md`; esta spec usa o nome novo só para alinhar com a proposta, e a correção do `plan.md` (ou a volta a `names`) depende da decisão. Em identificadores de código, o hífen não é válido (ex.: `k_blob_names`).
- **[QA-15] Aleatoriedade** *(proposta do parecer da Segurança, não decidida; threat-model L-16)*: toda aleatoriedade (VK, salts, nonces, recovery key, `DeviceId`, IDs) vem do CSPRNG do SO; se o SO falhar ao fornecê-la, a operação **falha fechada** com erro, sem fallback para PRNG com semente, relógio ou contador. Para o nonce, o uso do CSPRNG a cada selagem já é normativo (§6.1).
- A chave usada para **cifrar** blobs (se houver) é QA-11.
- **[N, ADR-005]** Toda chave e todo segredo intermediário (senha, saída do Argon2id, KEK, VK, subchaves) DEVE ser zerado depois do uso (`zeroize`/`secrecy`).

---

## 6. Envelope dos registros

### 6.1 Layout

Todo objeto `.rec` é um envelope. **[P, plan §3.2]** campos `version | kind | nonce | ciphertext`. **[L]** larguras:

| Offset | Tamanho | Campo | Valor |
|---|---|---|---|
| 0 | 1 | `env_version` | `u8` = `0` |
| 1 | 1 | `kind` | `u8`, tipo do registro (tabela 6.3) |
| 2 | 24 | `nonce` | 192 bits aleatórios |
| 26 | resto (≥ 16) | `ciphertext` | saída do XChaCha20-Poly1305, **incluindo** a tag de 16 bytes no final |

- **[N, ADR-005]** AEAD = **XChaCha20-Poly1305**, chave `k_records`, nonce de **192 bits aleatório** gerado pelo CSPRNG **a cada selagem**. Um nonce NUNCA é reutilizado: regravar um registro (mesmo com conteúdo idêntico) DEVE gerar nonce novo.
- **[L]** Envelope com menos de `26 + 16` bytes ou com tamanho acima de `MAX_RECORD` → corrompido (`Corrupt`), sem tentar decifrar.
- **[L]** Envelope com `env_version` desconhecido → não suportado (`Unsupported`), sem tentar decifrar, e com o tratamento de §11 (nunca substitui o registro local conhecido).
- **[L]** O leitor DEVE conferir que `kind` é o esperado para o caminho do objeto (`meta.rec` → meta, `groups/` → grupo, `items/` → item) **antes** de decifrar. Como `kind` entra no AAD, um envelope com `kind` adulterado também falha na autenticação.

### 6.2 AAD

**[N, Documento Principal §Criptografia; P, RS-03]** `AAD = vault_id ‖ record_id ‖ versão ‖ tipo`, o que impede trocar ou copiar registros entre cofres e entre posições.

**[L]** Codificação de largura fixa (34 bytes = 16 + 16 + 1 + 1, sem ambiguidade):

| Parte | Tamanho | Valor |
|---|---|---|
| `vault_id` | 16 | do header |
| `record_id` | 16 | ID do registro, **obtido do caminho** (bundle) ou do índice (packed), nunca de dentro do texto cifrado |
| `versão` | 1 | `env_version` do envelope |
| `tipo` | 1 | `kind` do envelope |

- **[L]** `record_id` de `meta.rec` = 16 bytes `0x00` (o ID nulo, reservado para isso; `kind` distinto evita colisão com itens e grupos).
- **[L]** Depois de decifrar, o leitor DEVE conferir que o `id` dentro do CBOR é igual ao `record_id` usado no AAD, e que `vault_id` de `meta.rec` é igual ao do header. Divergência → corrompido.
- A leitura de "versão" como `env_version` (e não como contador de revisão do registro) é a desta spec; confirmar na QA-9.
- O `record_id` de blobs (cujo ID é um HMAC, não 16 bytes) é QA-11. **[QA-11]** Se o blob usar envelope com este AAD e `record_id` = `BlobId` de 32 bytes, o AAD de blob teria 16 + 32 + 1 + 1 = **50 bytes**; isto é só o tamanho resultante dessa hipótese, não uma escolha.
- **Divergência registrada [QA-11]:** o parecer da Segurança (repetido na ADR-011, proposta) dá **54 B** para o AAD de blob, que corresponde ao antigo "38 B" desta seção + 16. O "38" era erro aritmético desta spec (a tabela acima sempre somou 34). Com os campos definidos aqui, os tamanhos consistentes são 34 B (registros) e 50 B (blobs). Se a Segurança pretendia 4 bytes a mais (algum campo ou separador), a composição precisa ser explicitada na decisão da QA-11; esta spec não inventa os 4 bytes.

### 6.3 Tipos de registro (`kind` do envelope)

**[L]**

| `kind` | Registro | Caminho no bundle |
|---|---|---|
| 0 | reservado (inválido) | |
| 1 | `MetaRecord` | `meta.rec` |
| 2 | `GroupRecord` | `groups/<id>.rec` |
| 3 | `ItemRecord` | `items/<aa>/<id>.rec` |
| 4 | blob de anexo | `blobs/<hmac>.blob` (QA-11) |
| 5 | blob de transbordo de histórico | `blobs/<hmac>.blob` (QA-11) |
| 6–255 | reservados | objeto desconhecido: preservar, não apagar, não interpretar |

### 6.4 Texto plano e padding

- **[L]** Texto plano antes do padding = um único item CBOR determinístico (o registro, seção 9).
- **[N, ADR-005]** O texto plano recebe **padding até um bucket de tamanho** antes de cifrar, para não vazar o comprimento de senhas e campos.
- A **tabela de buckets** e o **esquema de padding/remoção** são QA-1. Requisitos que qualquer escolha DEVE cumprir [L]:
  1. o padding fica **dentro** do AEAD (é autenticado);
  2. a remoção é inequívoca e não depende de segredo;
  3. o leitor DEVE rejeitar padding malformado como corrompido;
  4. o tamanho final é função só do tamanho do texto plano (determinístico).
- Opção recomendada para a QA-1 (**não normativa**): como o CBOR é autodelimitado, `plaintext = registro_cbor ‖ 0x00…` até o bucket; o leitor decodifica **um** item CBOR e exige que o restante seja todo `0x00`.

---

## 7. Recovery key e key file

- **[N, ADR-005; P, H1]** Na criação, o cofre gera uma **recovery key**, exibida **uma única vez**, que embrulha a VK num slot `kind = 2`. Ela desbloqueia o cofre e permite definir nova senha.
- **[N, Documento Principal §Criptografia (diagrama) e §Escopo e modelo de ameaças]** O key file é opcional e entra na derivação junto com a senha. A origem é o **diagrama do Documento Principal §Criptografia** (`Senha mestra --> Argon2id`, `Key file opcional --> Argon2id`, `Argon2id --> KEK`), não o texto da ADR-005, que não trata do key file. Dessa fonte, só a **ordem** é aceita como normativa: o key file entra **antes** do KDF. **Como** ele é lido e combinado com a senha segue a QA-6.
- Formato da recovery key (entropia, codificação legível, checksum) e sua derivação: QA-7. Leitura e combinação do key file: QA-6.
- A recovery key e o conteúdo do key file NÃO DEVEM ser gravados em nenhum objeto do cofre.

---

## 8. CBOR determinístico

### 8.1 Perfil

**[N, Documento Principal §Modelo de dados; P, RF-03, RNF-07]** Registros e corpo do header usam **CBOR com chaves inteiras e codificação determinística**, preservando campos desconhecidos.

**[L]** O perfil adotado é o *Core Deterministic Encoding* da **RFC 8949 §4.2.1**, com as restrições abaixo:

1. Inteiros, comprimentos e tags na forma mais curta.
2. Só comprimentos definidos (indefinite-length proibido).
3. Chaves de mapa ordenadas pela ordem lexicográfica dos bytes da **chave codificada**.
4. Chaves duplicadas → corrompido.
5. **Floats proibidos** (nenhum campo do formato usa ponto flutuante).
6. **Tags CBOR proibidas** (tipo maior 6), salvo se uma versão futura desta spec as introduzir.
7. Valores simples permitidos: `false`, `true`, `null`. `undefined` e outros simples → corrompido.
8. Texto (`tstr`) DEVE ser UTF-8 válido. Esta spec não aplica normalização Unicode ao CBOR. (A normalização da **senha** na entrada do KDF é outra questão: QA-6.)
9. O leitor DEVE rejeitar entrada não determinística (por exemplo, inteiro em forma não mínima ou mapa fora de ordem), para que reserializar produza exatamente os mesmos bytes [P, RNF-07].

A escolha do crate que implementa este perfil é a tarefa C-010 [P].

**[L]** Versões futuras desta spec, e qualquer campo novo, DEVEM respeitar este perfil (inclusive as regras 5 a 7), para que leitores antigos possam preservar e regravar os campos sem alterar bytes. Uma exceção (por exemplo, introduzir tags) só pode vir com nova versão de formato.

### 8.2 Chaves

- **[L]** Estruturas do formato são mapas com **chaves inteiras não negativas**. As chaves 0–23 cabem em 1 byte e são usadas para os campos mais frequentes.
- **[L]** Chaves negativas ficam reservadas para extensões experimentais e NÃO DEVEM ser emitidas pela 0.1.0.
- **[L]** Mapas de **dados** (nomes de campo, `ext`, version vector) usam chaves `tstr` ou `bstr`, conforme definido em cada estrutura.

### 8.3 Campos desconhecidos

- **[N, Documento Principal §Modelo de dados]** O leitor DEVE **preservar** chaves desconhecidas de qualquer mapa estrutural e regravá-las intactas. Como a entrada já é determinística (regra 8.1.9), o valor é regravado byte a byte, na posição dada pela regra 8.1.3.
- **[L]** O leitor NÃO DEVE interpretar nem validar a semântica de um campo desconhecido, mas DEVE aplicar a ele os limites genéricos de 8.4.
- A regra de merge para campos desconhecidos quando duas réplicas trazem valores diferentes é QA-13 (a reconciliar com `sync-v0.md` §6 e Q-12).

### 8.4 Limites de decodificação

**[P, RS-08]** O decodificador DEVE impor limites de tamanho, profundidade e contagem. **[L]** constantes nomeadas (valores: QA-8):

| Constante | Limita |
|---|---|
| `MAX_HEADER_BODY` | `body_len` do header |
| `MAX_RECORD` | tamanho de um envelope `.rec` |
| `MAX_BLOB` | tamanho de um blob |
| `MAX_DEPTH` | profundidade de aninhamento CBOR |
| `MAX_ITEMS` | elementos por array/mapa |
| `MAX_STR` | tamanho de um `tstr`/`bstr` |
| `MAX_SLOTS` | slots no header |
| `MAX_PACK_ENTRIES` | entradas no índice do packed |
| limites de `KdfParams` | mínimos e máximos de `m_kib`, `t`, `p` |

Ultrapassar um limite → corrompido, sem alocar o tamanho declarado.

- **[L]** Mapeamento para o erro da fachada (engine-api §6): limite excedido em dado vindo do **endpoint ou do próprio cofre** (header, envelope, CBOR decifrado, blob, pack, listagem) → `Corrupt`. `LimitExceeded` fica reservado a **argumento de API** e a **arquivo escolhido pelo usuário** (anexo a adicionar, `.kdbx` a importar, key file), em que o usuário pode agir sobre a causa.

---

## 9. Esquema dos registros

Esta seção define só a **codificação**. Semântica (ordem do HLC, quando um campo está em conflito, tombstone, GC, poda do histórico) está em `sync-v0.md` [N, ADR-003].

### 9.1 Tipos comuns

**[L]**

| Tipo | Codificação |
|---|---|
| `Hlc` | array `[wall_ms: uint, counter: uint, device: DeviceId]` |
| `Dot` | array `[device: DeviceId, seq: uint]` |
| `Versioned<T>` | mapa `{1: valor T, 2: at Hlc, 3: dot Dot}` + chaves desconhecidas |
| `VersionVector` | mapa `{DeviceId (bstr) → contador (uint)}` |
| `Field` | mapa `{1: value tstr, 2: protected bool}` + chaves desconhecidas |

- **[N, ADR-003]** `Hlc` tem os componentes `(wall_ms, counter, device)`; `Dot` é `(device, seq)`; cada escrita de campo carrega `(valor, Hlc, dot)`.
- **[L]** `Hlc` e `Dot` são arrays (fechados, sem extensão) porque a ordem dos componentes é parte da semântica; extensões vão no `Versioned` que os contém.
- Faixas dos inteiros: o esboço do Documento Principal (§Modelo de dados, l.192–193) usa `counter: u32` e `seq: u64`, e sync §5.1 já fixa `counter` em `u32`. *Proposta do parecer da Segurança, não decidida* (registrada em sync Q-01/Q-03): o leitor rejeita `counter` > `u32::MAX` ou `seq` > `u64::MAX` como corrompido. Até a decisão, a regra de rejeição não é normativa.
- **[L]** `value` de um campo é `tstr`. Campos com `protected = true` são segredos: a implementação DEVE mantê-los em tipos zeráveis depois de decifrar e NÃO DEVE expô-los em logs, `Debug`, erros ou eventos [P, RS-07].

### 9.2 `ItemRecord` (`kind` = 3)

**[L]** Mapa:

| Chave | Campo | Tipo | Notas |
|---|---|---|---|
| 1 | `id` | bstr (16) | = `record_id` do AAD |
| 2 | `kind` | uint | `ItemKind` (9.3) |
| 3 | `fields` | mapa `{FieldKey (tstr) → Versioned<Field>}` | |
| 4 | `parent` | `Versioned<GroupId>` | mover = mudar este campo [N] |
| 5 | `tags` | `Versioned<array de tstr>` | LWW do conjunto inteiro [N]; array ordenado (ordem de bytes UTF-8) e sem repetição [L] |
| 6 | `attachments` | mapa `{AttachmentId (bstr) → Versioned<BlobRef ou null>}` | `null` = anexo removido |
| 7 | `trashed` | `Versioned<bool>` | lixeira, reversível [N] |
| 8 | `tombstone` | `Hlc` | ausente = não excluído; presente = exclusão definitiva, campos apagados [N] |
| 9 | `vv` | `VersionVector` | [N] |
| 10 | `history` | array de `HistoryEntry` (9.6) | [N] |
| 11 | `ext` | mapa `{tstr → bstr}` | passthrough (9.7) [N] |
| outras | desconhecidas | | preservar |

**[L]** `FieldKey`: nomes padrão `title`, `username`, `password`, `url`, `notes`, `otp`; campos do usuário com prefixo `custom:` seguido do nome (`custom:<nome>`) [N, Documento Principal; P, RF-06]. Outros nomes sem prefixo são reservados para versões futuras e DEVEM ser preservados. Nomes padrão para `Card`, `Identity` e `SshKey`: QA-18.

**Provisório (remoção de campo):** este esquema não tem "lápide de campo". Remover um campo apagando a chave de `fields` não converge, porque a réplica que ainda tem a chave a traz de volta no merge. A codificação de um valor versionado "ausente" depende de sync Q-08 (engine-api Q-22) e pode acrescentar uma variante a `Versioned<Field>`.

**Campos propostos, não decididos** (sem número de chave até a decisão; nenhuma implementação pode emiti-los):
- `favorite` (`Versioned<bool>`): "favoritar" é pedido pela H4, mas não existe no modelo de dados. **QA-16** (engine-api Q-06).
- `created` (`Hlc`, opcional): data de criação do item, que o `ItemRecord` não guarda. **QA-17** (engine-api Q-25).

**[L]** `BlobRef`: mapa `{1: blob_id bstr, 2: size uint, 3: name tstr, 4: media_type tstr opcional}` + chaves desconhecidas. `size` é o tamanho do conteúdo em claro. O nome do anexo fica dentro do registro cifrado, nunca no nome do arquivo.

### 9.3 `ItemKind`

**[N, Documento Principal §Modelo de dados; P, RF-06]** Tipos fixos + campos `custom:*`. **[L]** valores:

| Valor | `ItemKind` | Status na 0.1.0 |
|---|---|---|
| 0 | reservado (inválido) | |
| 1 | `Login` | ativo |
| 2 | `SecureNote` (Nota segura) | ativo |
| 3 | `Card` (Cartão) | ativo |
| 4 | `Identity` (Identidade) | ativo |
| 5 | `SshKey` (Chave SSH) | ativo |
| 6 | **`Passkey`** | **RESERVADO** |
| 7–1023 | reservados para tipos futuros desta spec | |
| outros | desconhecidos | |

**`ItemKind::Passkey` (reservado)** [N, Documento Principal §Questões em aberto "Passkeys"; P, H4, RF-06]:

- O valor `6` está reservado para passkeys (WebAuthn). A 0.1.0 **não define** campos, semântica nem UI para ele.
- O leitor 0.1.0 DEVE aceitar um `ItemRecord` com `kind = 6`, fazer merge dele como qualquer item (pelos campos genéricos de 9.2) e **regravá-lo sem perda**, incluindo campos e chaves que não conhece.
- A 0.1.0 NÃO DEVE criar itens `Passkey` nem alterar o `kind` de um item existente para `6` ou a partir de `6`.
- A mesma regra vale para qualquer valor de `kind` desconhecido: aceitar, preservar, não interpretar. A forma como a fachada expõe esses itens é definida no contrato do `vault-engine` (C-005).

### 9.4 `GroupRecord` (`kind` = 2)

**[L]** Mapa:

| Chave | Campo | Tipo | Notas |
|---|---|---|---|
| 1 | `id` | bstr (16) | = `record_id` do AAD |
| 2 | `name` | `Versioned<tstr>` | |
| 3 | `parent` | `Versioned<GroupId ou null>` | `null` = raiz |
| 7 | `trashed` | `Versioned<bool>` | |
| 8 | `tombstone` | `Hlc` | |
| 9 | `vv` | `VersionVector` | |
| 10 | `history` | array de `HistoryEntry` | |
| 11 | `ext` | mapa `{tstr → bstr}` | ex.: ícone e dados do grupo KDBX |
| outras | desconhecidas | | preservar |

Os números 7–11 coincidem com os de `ItemRecord` de propósito.

### 9.5 `MetaRecord` (`meta.rec`, `kind` = 1)

**[N, Documento Principal §Layout físico; P, RF-07]** `meta.rec` guarda nome do cofre, configuração, registro de dispositivos, `gc_horizon` e o **campo reservado do checkpoint anti-rollback**.

**[L]** Mapa:

| Chave | Campo | Tipo | Notas |
|---|---|---|---|
| 1 | `vault_id` | bstr (16) | DEVE ser igual ao do header |
| 2 | `name` | `Versioned<tstr>` | nome do cofre |
| 3 | `config` | mapa `{uint → Versioned<qualquer>}` | chaves em 9.5.1 |
| 4 | `devices` | mapa `{DeviceId (bstr) → DeviceEntry}` | registro de dispositivos [N, ADR-003] |
| 5 | `gc_horizon` | `Hlc` | semântica em `sync-v0.md` [N, ADR-003]. **Provisório:** tipo e codificação podem mudar até sync Q-11 fechar (tipo, quem avança, referência de tempo) |
| 6 | `checkpoint` | qualquer CBOR | **RESERVADO** (9.5.2) |
| 9 | `vv` | `VersionVector` | |
| 11 | `ext` | mapa `{tstr → bstr}` | |
| outras | desconhecidas | | preservar |

**[L]** `DeviceEntry`: mapa `{1: name Versioned<tstr>, 2: added Hlc, 3: retired Versioned<bool>}` + chaves desconhecidas. Campos de progresso de sync por dispositivo, se o GC precisar deles, são definidos em `sync-v0.md` e entram como novas chaves deste mapa.

**Campos propostos, não decididos** (sync Q-11; destino proposto: ADR-012, status proposto). Sem número de chave até a decisão; nenhuma implementação pode emiti-los:
- em `MetaRecord`: `gc_collected`, mapa `{ItemId/GroupId (bstr 16) → Hlc do tombstone coletado}`, evidência autenticada usada pelo rebase, com retenção mínima proposta de 2 × `gc_min_age_days`;
- em `DeviceEntry`: "visto até" (`Hlc` ou `VersionVector`), avançado pelo próprio dispositivo, para provar que "todos os dispositivos ativos viram" um tombstone.

#### 9.5.1 Chaves de `config`

**[L]** Só os números ficam aqui; valores padrão e semântica em `sync-v0.md`:

| Chave | Configuração | Origem |
|---|---|---|
| 1 | `history_max` (N do histórico por item) | [N, Documento Principal §Histórico] |
| 2 | `gc_min_age_days` (padrão 90) | [N, ADR-003] |
| 3 | `hlc_max_skew_ms` (limite de avanço do HLC) | [N, ADR-003] existência; **provisório** quanto a valor padrão, semântica do limite e se fica no cofre ou no dispositivo até sync Q-01 fechar |
| outras | desconhecidas | preservar |

#### 9.5.2 Campo reservado `checkpoint` (chave 6)

**[N, Documento Principal §Questões em aberto "Anti-rollback"]** O checkpoint assinado (hash do conjunto de `(id, vv)` assinado com chave derivada da VK) fica para a **F7**; a spec v0 **reserva o campo** para que versões antigas o preservem.

Regras para a 0.1.0 [L]:

- A 0.1.0 NÃO DEVE gravar a chave 6 num `meta.rec` que não a tenha.
- Se a chave 6 existir, a 0.1.0 DEVE preservá-la **byte a byte** (o item CBOR inteiro) ao regravar `meta.rec`, NÃO DEVE interpretá-la e NÃO DEVE recusar o cofre por causa do conteúdo dela (além dos limites genéricos de 8.4).
- A 0.1.0 NÃO DEVE usar a presença ou o conteúdo do checkpoint em nenhuma decisão de segurança.
- Como fazer merge da chave 6 quando duas réplicas trazem valores diferentes é QA-13 (a regra de desconhecidos vale também aqui). A codificação futura DEVERIA permitir uma escolha determinística por réplicas antigas (por exemplo, embrulhar o valor num `Versioned`); isso é decisão da F7.

Até a F7 vale a proteção já decidida: um dispositivo nunca regride para um estado mais antigo do que já viu [P, RS-11; semântica em `sync-v0.md`].

### 9.6 `HistoryEntry`

**[L]** Mapa:

| Chave | Campo | Tipo | Notas |
|---|---|---|---|
| 1 | `at` | `Hlc` | momento da versão substituída |
| 2 | `fields` | mapa `{FieldKey → Versioned<Field>}` | valores da versão substituída |
| 3 | `flags` | uint (bits) | bit 0 = `conflict` [N, ADR-003]; demais bits reservados |
| 4 | `reviewed` | bool | conflito já revisado (perdedores não revisados não são podados [N]) |
| 5 | `overflow` | `BlobRef` | histórico antigo movido para blob [N, Documento Principal §Histórico] |
| outras | desconhecidas | | preservar |

O que uma entrada guarda, quando é criada e quando é podada: `sync-v0.md`.

**Provisório (identidade da entrada):** hoje a única identificação da entrada é `at` (`Hlc`). O merge de `history` precisa de uma identidade estável e determinística (a recomendação de sync Q-06 é o dot do valor substituído), e o contrato do engine deriva `HistoryEntryId` dela (engine-api Q-18). Esta tabela pode ganhar uma chave (ex.: `dot`) quando sync Q-06 fechar.

### 9.7 `ext`

- **[N, ADR-006]** Dados de KDBX não mapeados vão em `ext` com chaves `kdbx.*` (por exemplo, CustomData, AutoType, ícones) e DEVEM ser preservados no round-trip.
- **[L]** O prefixo `kdbx.` é reservado ao adapter KDBX; o prefixo `lockmesh.` é reservado a esta spec. Chaves `ext` desconhecidas DEVEM ser preservadas.
- **[L]** Valores de `ext` são `bstr` opacos. Se um valor `kdbx.*` vier de um campo protegido no KDBX, ele é segredo e segue as mesmas regras de 9.1.

---

## 10. Layouts físicos

### 10.1 Bundle (layout de rede)

**[N, ADR-004; Documento Principal §Layout físico]**

```text
<Cofre>.lmv/                # extensão provisória
├─ header
├─ meta.rec
├─ groups/<id>.rec
├─ items/<aa>/<id>.rec      # sharding pelos 2 primeiros hex do id
└─ blobs/<hmac>.blob        # anexos imutáveis
```

- **[N]** O nome do arquivo é o ID aleatório do registro; ele não revela conteúdo [N, ADR-005].
- **[L]** `<id>` = 32 caracteres hex minúsculos do ID de 16 bytes, sem hífens. `<aa>` = os 2 primeiros caracteres de `<id>`.
- **[L]** `<hmac>` = hex minúsculo do `BlobId` (QA-10).
- **[L]** O leitor DEVE validar cada nome contra estes padrões exatos antes de usá-lo: nada de `..`, separadores extras, maiúsculas ou caracteres fora de `[0-9a-f]`. Um `.rec` em `items/<aa>/` cujo `<id>` não comece por `<aa>` → corrompido.
- **[L]** Arquivos que não seguem nenhum padrão DEVEM ser ignorados e NÃO DEVEM ser apagados pelo leitor, salvo as cópias de conflito de terceiros, cujo tratamento está em `sync-v0.md` [P, H12].
- **[N]** Há **um arquivo por item**, compartilhado por todos os dispositivos; não há arquivos por dispositivo [N, ADR-004].

### 10.2 Packed (arquivo único)

**[N, ADR-004]** Arquivo único com **os mesmos registros**, para uso local, pendrive e backup. A conversão nos dois sentidos copia os bytes de cada objeto **sem recifrar**; o AAD continua válido porque `record_id` vem do caminho, que o packed preserva [P, RF-04].

**[L]** Layout (estrutura "índice + registros" do `plan.md` §3.2):

| Parte | Conteúdo |
|---|---|
| `pack_magic` | 4 bytes ASCII `LMP0` (`4C 4D 50 30`) |
| `pack_version` | `u16` = `0` |
| `entry_count` | `u32` |
| índice | `entry_count` entradas (abaixo), ordenadas por `path` (ordem de bytes) |
| dados | concatenação dos objetos, na ordem do índice |

Entrada do índice:

| Campo | Tamanho | Notas |
|---|---|---|
| `path_len` | `u16` | |
| `path` | `path_len` | caminho relativo do bundle em UTF-8 (`header`, `meta.rec`, `groups/<id>.rec`, `items/<aa>/<id>.rec`, `blobs/<hmac>.blob`) |
| `offset` | `u64` | início do objeto, contado a partir do início da região de dados |
| `length` | `u64` | tamanho do objeto |

Regras [L]:

- Exatamente uma entrada `header` e uma `meta.rec`.
- `path` DEVE seguir os mesmos padrões de 10.1; caminhos duplicados → corrompido.
- Objetos DEVEM ser contíguos, sem sobreposição e sem lacuna, na ordem do índice; o arquivo termina no fim do último objeto.
- `entry_count` ≤ `MAX_PACK_ENTRIES` e cada `length` ≤ o limite do tipo de objeto, checados antes de alocar.
- Com o layout acima, dois packs com o mesmo conjunto de objetos têm bytes idênticos.
- Integridade do pack como um todo (índice truncado, entrada omitida) não é coberta: cada objeto é autenticado isoladamente. Ver QA-12.
- A extensão `.lmp` é provisória [N, Documento Principal §Nome do projeto].

---

## 11. Compatibilidade e evolução

- **[L]** `format_version` (header) e `pack_version` (packed) mudam só em mudança incompatível. Leitor que encontra versão maior DEVE recusar sem gravar.
- **[L]** `env_version` muda se o layout do envelope ou do AAD mudar. Envelopes de versões diferentes podem coexistir no mesmo cofre durante uma migração. O leitor que não conhece um `env_version` NÃO DEVE apagar o objeto remoto, e além disso **[S]** (parecer da Segurança registrado, threat-model T-58):
  1. o objeto NUNCA substitui um registro local conhecido do mesmo caminho; a versão local continua sendo a usada;
  2. a leitura resulta em `Unsupported` para aquele objeto (sinalizado ao chamador, sem dados do objeto).
- O comportamento de **sync** diante desse objeto (não propagá-lo a espelhos; continuar reenviando o registro local no push) é protocolo, não formato: está em `sync-v0.md` §13 e Q-16, junto com a tensão de uma migração legítima de `env_version`.
- **[N]** Campos novos entram como chaves novas em mapas existentes; leitores antigos os preservam (8.3).
- Reservas desta versão: `ItemKind::Passkey` (9.3), `meta.rec` chave 6 `checkpoint` (9.5.2), `kind` de envelope 6–255, chaves 3–63 do corpo do header, chaves CBOR negativas, prefixos `lockmesh.` e `kdbx.` em `ext`, bits 1+ de `HistoryEntry.flags`.

---

## 12. Considerações de segurança (resumo)

O modelo completo está em `spec/threat-model.md`. Pontos que dependem do formato:

- **Metadados visíveis ao host** [N, Documento Principal]: quantidade de itens e grupos, horários de mudança, distribuição dos shards, tamanho de cada objeto (reduzido ao bucket pelo padding), existência e tamanho dos blobs (QA-11) e o header inteiro (inclusive `KdfParams` e número de slots).
- **IDs iguais aos do KDBX** [N, ADR-006]: um cofre importado expõe nos nomes de arquivo os mesmos UUIDs do `.kdbx` de origem, o que permite correlacionar os dois arquivos.
- **Parâmetros KDF sem autenticação prévia**: ver 4.4 e QA-8.
- **Rollback**: o MAC do header e o AEAD dos registros não impedem que o host sirva versões antigas válidas (inclusive um header antigo com slot da senha anterior) ou omita registros. A mitigação v0 é local (RS-11); o checkpoint fica para a F7 (9.5.2).
- **Nonce**: aleatório de 192 bits a cada selagem; nenhuma regravação reutiliza nonce [N, ADR-005].

---

## 13. Vetores de teste

Publicados em `spec/vectors/` na tarefa C-022 [P], cruzados com libsodium para XChaCha20-Poly1305 [N, ADR-005; P, RS-14]. Conjuntos esperados:

1. Argon2id com `KdfParams` dados → saída.
2. HKDF: VK → `k_records`, `k_blob-names`, `k_header_mac` (depende da QA-2).
3. Embrulho e desembrulho de slot (depende de QA-4, QA-6, QA-7).
4. Header completo com MAC (depende da QA-3).
5. Envelope: `vault_id`, `record_id`, `kind`, nonce, chave, texto plano → bytes; e casos negativos (AAD trocado, `kind` trocado, tag adulterada, padding malformado).
6. CBOR: registro → bytes determinísticos; entradas não determinísticas que DEVEM ser rejeitadas; registro com chaves desconhecidas, `kind = 6` e `checkpoint` preservados no round-trip.
7. Bundle ↔ packed: mesmo conjunto de objetos → pack byte a byte igual.

---

## 14. Questões em aberto

Nenhuma destas questões foi decidida por ADR aceita. Cada uma precisa de decisão (nova ADR, ou parecer da Segurança registrado como complemento da ADR-005) **antes** das tarefas listadas em "Bloqueia". As recomendações citadas no texto são não normativas. A coluna "Destino proposto" aponta a ADR que trata a questão; enquanto ela estiver com status **proposto**, a questão continua aberta.

| ID | Questão | Bloqueia | Onde | Destino proposto |
|---|---|---|---|---|
| QA-1 | Tabela de buckets de padding e esquema de padding/remoção | C-020, C-022, C-031 | 6.4 | ADR-011 §QA-1 |
| QA-2 | HKDF: função de hash, salt, bytes exatos de `info` para `records`, `blob-names` (renomeação proposta; `plan.md` §3.1 usa `names`), `header-mac`; se `vault_id` entra no `info`; tamanho das subchaves | C-020, C-022 | 5 | ADR-011 §QA-2 |
| QA-3 | MAC do header: algoritmo (ex.: HMAC-SHA-256) e tamanho da tag `M`; `header_epoch` proposto como chave 3 do corpo (4.2) | C-020, C-022, C-031 | 4.1, 4.2, 4.5 | ADR-011 §QA-3 (semântica entre dispositivos: ADR-012, sync Q-14) |
| QA-4 | Embrulho da VK nos slots: AEAD (ex.: o mesmo XChaCha20-Poly1305), nonce e AAD do slot (ex.: amarrar `vault_id` e `kind` do slot). Notar que XChaCha20-Poly1305 não é *key-committing* (threat-model T-60) | C-020, C-022 | 4.3 | ADR-011 §QA-4 |
| QA-5 | Versão do Argon2 aceita (ex.: só `0x13`) | C-020 | 4.4 | ADR-011 §QA-5 |
| QA-6 | Key file: como ler (arquivo inteiro? formatos do KeePass?), como combiná-lo com a senha na entrada do Argon2id (a ordem, key file antes do KDF, já vem do diagrama do Documento Principal §Criptografia, ver §7), tamanho da saída do Argon2id; se o slot registra que exige key file (campo `keyfile`); **normalização Unicode da senha** antes do Argon2id (proposta da ADR-011, status proposto: NFC, para que a mesma senha digitada em SOs diferentes gere a mesma entrada do KDF; engine-api U5, Q-02) | C-020, C-022, C-034 | 4.3, 4.4, 7 | ADR-011 §QA-6 |
| QA-7 | Recovery key: entropia, codificação legível e checksum; se passa por KDF (e com quais parâmetros) ou por HKDF; se o slot `kind = 2` tem `KdfParams` | C-020, C-022, C-038 | 4.3, 7 | ADR-011 §QA-7 |
| QA-8 | Valores dos limites de 8.4 e mínimos/máximos de `KdfParams` (piso contra rebaixamento, teto contra negação de serviço); propostas do parecer da Segurança, não decididas: no máximo 2 slots do mesmo `kind` (4.3, threat-model T-57) e escrita de slot sempre recalibra, nunca copia `KdfParams` (4.4) | C-021, C-031, C-032 | 4.3, 4.4, 8.4 | ADR-011 §QA-8 |
| QA-9 | Confirmar que "versão" no AAD é a versão do envelope (`env_version`) e não um contador de revisão do registro | C-031 | 6.2 | ADR-011 §QA-9 |
| QA-10 | `BlobId`: algoritmo do HMAC e largura (ex.: HMAC-SHA-256, 32 bytes → 64 hex) | C-020, C-031 | 3, 10.1 | ADR-011 §QA-10 |
| QA-11 | Blobs: são cifrados com envelope? Com `k_records` ou outra subchave? Qual `record_id` no AAD (o ID tem 32 bytes, não 16)? Têm padding? O HMAC é calculado sobre o conteúdo em claro (como diz a ADR-005) e, se for, o leitor confere o HMAC depois de decifrar? Tamanho do AAD de blob: 50 B com os campos desta spec vs 54 B no parecer (6.2) | C-022, C-031 | 2, 6.2, 6.3, 12 | ADR-011 §QA-11 |
| QA-12 | Integridade do pack como um todo (MAC sobre o índice?) ou aceitar que só cada objeto é autenticado, como no bundle | C-031 | 10.2 | ADR-011 §QA-12 |
| QA-13 | Merge de campos desconhecidos (incluindo o `checkpoint` reservado) quando duas réplicas trazem valores diferentes: regra determinística a definir junto com `sync-v0.md` (§6, Q-12) | C-030, C-050 | 8.3, 9.5.2 | ADR-011 §QA-13 |
| QA-14 | `DeviceId`: largura e geração (a definir em `sync-v0.md`; esta spec o trata como `bstr`). Até a decisão vale o limite **provisório** do contrato do engine (≤ 32 bytes validados). Proposta do parecer da Segurança, não decidida: largura fixa de 16 bytes, unificada com sync Q-02 e engine-api §3.2 | C-030, C-059 | 3, 9.1 | ADR-011 §QA-14 |
| QA-15 | Aleatoriedade: CSPRNG do SO para VK, salts, recovery key, `DeviceId` e IDs; falha fechada se o SO falhar (o nonce já está fixado em 6.1) | C-020 | 5 | ADR-011 §Aleatoriedade |
| QA-16 | "Favoritar" (H4): campo `favorite: Versioned<bool>` no `ItemRecord` ou outra forma (engine-api Q-06) | C-034 | 9.2 | nenhum ainda |
| QA-17 | Data de criação do item: chave opcional `created: Hlc` no `ItemRecord` ou derivar do histórico (engine-api Q-25) | C-034 | 9.2 | nenhum ainda |
| QA-18 | Nomes padrão de campos de `Card`, `Identity` e `SshKey` (número, validade, CVV, documento, chave privada...) e a proteção padrão de cada um; até a decisão, a UI os grava como `custom:*` (engine-api IS3, Q-17) | C-034 | 9.2 | nenhum ainda |
