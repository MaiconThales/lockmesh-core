# Lockmesh: protocolo de sincronização v0 (`sync-v0`)

| Campo | Valor |
|---|---|
| Documento | `spec/sync-v0.md` |
| Versão do protocolo | v0 (rascunho; publicado junto com a tag do core, `[plan]`) |
| Status | **rascunho**: parecer da Segurança registrado como propostas e correções dos validadores aplicadas; aguarda nova validação (tarefa C-007). As questões do §16 seguem abertas; ADR-011, ADR-012 e ADR-013 estão com status **proposto** |
| Fontes normativas | ADR-003 (modelo de sincronização), ADR-004 (layout físico, transportes e failover) e as seções do Documento Principal para as quais elas apontam: "Sincronização e conflitos", "Layout físico", "Endpoints, sondagem e failover" |
| Documentos irmãos | `spec/format-v0.md` (bytes, CBOR, envelope, AAD, header, `meta.rec`), `spec/threat-model.md`, contrato do `vault-engine` (C-005) |
| Criado em | 2026-12-01 |

---

## 0. Convenções

- **DEVE**, **NÃO DEVE**, **DEVERIA** e **PODE** têm o sentido de MUST, MUST NOT, SHOULD e MAY da RFC 2119.
- Toda regra normativa traz a sua origem entre colchetes:
  - `[ADR-003]`, `[ADR-004]`: decisão aceita.
  - `[DP: <seção>]`: seção do Documento Principal coberta por uma ADR aceita ("Detalhes" da ADR).
  - `[spec RS-xx]`, `[spec RF-xx]`: requisito do SDD aprovado `.spec/0.1.0/spec.md`.
  - `[plan]`: **informativo**. Vem do plano técnico (`.spec/0.1.0/plan.md`), não de uma ADR; pode mudar sem nova ADR.
- O que nenhuma dessas fontes determina **não** é normativo aqui: vira uma questão em aberto na [§16](#16-questões-em-aberto) (`Q-xx`). Onde há uma recomendação, ela é do Arquiteto e **não** é decisão.
- Esta spec descreve o **modelo lógico** e o **protocolo**. Nomes de campo são lógicos; a codificação (chaves CBOR inteiras, layout de bytes, envelope, AAD, padding) está em `spec/format-v0.md` e não é repetida aqui.

## 1. Escopo

Cobre:
- o relógio (HLC), os dots e os version vectors;
- a função de merge de registros e a detecção de conflitos;
- lixeira, tombstones, GC e rebase;
- o protocolo pull/push sobre um `BlobStore` "burro" (pasta local/montada e WebDAV na v1);
- sondagem de endpoints, modos `failover`/`espelho` e operação offline.

Não cobre:
- criptografia e formato de bytes (`format-v0.md`);
- S3, SFTP e servidor próprio (v2/v3) `[ADR-004]`;
- checkpoint anti-rollback assinado (F7; o campo é só reservado em `meta.rec`, ver `format-v0.md`) `[DP: Questões em aberto]`;
- compartilhamento entre pessoas (fora do produto). O sync é só entre dispositivos da mesma pessoa.

## 2. Princípios

1. **CRDT baseado em estado.** Cada réplica guarda registros completos; sincronizar é fundir estados. O merge DEVE ser comutativo, associativo e idempotente `[ADR-003]` `[DP: Relógio e merge]`.
2. **Qualquer endpoint é só mais uma réplica.** Como o merge converge em qualquer ordem, failover e espelhamento são seguros `[ADR-003]`.
3. **Convergência determinística.** Duas réplicas que viram o mesmo conjunto de mudanças DEVEM ter o mesmo estado, em qualquer ordem e por qualquer endpoint `[DP: Visão e princípios]` `[spec RNF-07]`.
4. **Nunca perder dado silenciosamente.** Em conflito, o perdedor vai para o histórico com a marca `conflict` `[ADR-003]`.
5. **Endpoint não confiável.** Todo dado vindo do endpoint é não confiável e DEVE ser validado antes do uso (ver [§13](#13-validação-de-dados-remotos)) `[spec RS-08]`.
6. **Local-first.** Toda edição vai primeiro para a réplica local; a rede só converge réplicas `[ADR-004]`.

## 3. Terminologia

| Termo | Definição |
|---|---|
| Dispositivo | Uma instalação que participa do cofre, identificada por um `DeviceId` registrado em `meta.rec` `[DP: Layout físico]` |
| Réplica local | Cópia completa e cifrada do cofre num dispositivo `[ADR-004]` |
| Endpoint | Local remoto que guarda uma réplica no layout bundle (pasta, WebDAV) `[ADR-004]` |
| Registro | Unidade de sync: um item (`items/<aa>/<id>.rec`), um grupo (`groups/<id>.rec`) ou o `meta.rec` `[ADR-004]` |
| Escrita | Uma alteração local de um valor versionado (campo, `parent`, `tags`, anexo, `trashed`) |
| HLC | Hybrid Logical Clock `(wall_ms, counter, device)` com ordem total `[DP: Modelo de dados]` |
| Dot | Identificador `(device, seq)` de uma escrita `[ADR-003]` |
| Version vector (`vv`) | Mapa `DeviceId → contador`, por item `[ADR-003]` |
| Estado de sync | Por réplica local: mapa `caminho → etag` do que já foi visto no endpoint, mais a fila *dirty* `[DP: Algoritmo de sync]` `[spec RF-08]` |
| Dirty | Registro local alterado e ainda não confirmado no endpoint `[DP: Endpoints, sondagem e failover]` |
| Tombstone | Marca de exclusão definitiva que se propaga pelo sync antes do GC `[DP: Exclusões e tombstones]` |

## 4. Modelo lógico do registro

Os nomes abaixo são lógicos. A forma Rust no Documento Principal é rascunho; a codificação final está em `format-v0.md`.

| Campo do item | Tipo lógico | Regra de merge |
|---|---|---|
| `id` | 16 bytes (UUID, igual ao do KDBX) | Imutável; dois registros só se fundem se o `id` for igual |
| `kind` | `ItemKind` | Ver Q-13 |
| `fields` | mapa `FieldKey → Versioned<Field>` | LWW por chave, pelo HLC (§6) |
| `parent` | `Versioned<GroupId>` | LWW pelo HLC; mover um item é só mudar `parent` `[DP: Modelo de dados]` |
| `tags` | `Versioned<conjunto de strings>` | LWW do conjunto inteiro na v1 `[DP: Modelo de dados]` |
| `attachments` | mapa `AttachmentId → Versioned<Option<BlobRef>>` | LWW por chave |
| `trashed` | `Versioned<bool>` | LWW pelo HLC (§8.1) |
| `tombstone` | `Option<Hlc>` | §8.2 e Q-09 |
| `vv` | version vector | Máximo ponto a ponto `[ADR-003]` |
| `history` | lista de `HistoryEntry` | Ver §9 e Q-06 |
| `ext` | mapa `String → bytes` | Preservado; regra de merge em Q-12 |

`Versioned<T>` = `{ value: T, at: Hlc, dot: Dot }` `[DP: Modelo de dados]`. No resto do documento, "valor versionado" é qualquer `Versioned<T>` acima.

Os grupos são registros próprios `[DP: Modelo de dados]`, e `GroupRecord` usa o mesmo modelo de valores versionados e `vv` `[spec RF-05]`. A lista exata de campos de grupo está em `format-v0.md`.

## 5. Relógio, dots e version vectors

### 5.1 HLC

- Um HLC é a tripla `(wall_ms: u64, counter: u32, device: DeviceId)` `[DP: Modelo de dados]`.
- **Ordem total:** compara-se `wall_ms`, depois `counter`, depois `device` como desempate `[DP: Relógio e merge]`. A ordem entre `DeviceId` e a sua codificação estão em Q-02.
- *(interpretação)* O HLC local não regride e cada escrita local recebe um HLC maior que todos os que o próprio dispositivo já emitiu. A regra de avanço ao **observar** HLCs remotos, inclusive o caso em que o remoto passa do limite do §5.2, está em Q-01.
- `wall_ms` é o tempo de parede do dispositivo em milissegundos; a época de referência está em Q-01.

### 5.2 Limite de drift (relógio adiantado)

Regra aceita `[DP: Relógio e merge, regra 4]` `[ADR-003, Riscos]` `[spec RS-12]`:

- Ao observar um HLC remoto com `wall_ms` **muito à frente** do relógio local, a implementação DEVE emitir um **aviso** (no `vault-engine`, o evento `ClockSkew` `[plan]`).
- O HLC local DEVE avançar **sem ultrapassar um limite configurável** `L`. *(interpretação, a confirmar em Q-01)* O limite é medido em relação ao relógio de parede local: o `wall_ms` do HLC local não passa de `relógio_local + L`.

Não estão determinados (ver Q-01): o valor padrão de `L`, o que acontece com a contagem quando o limite é atingido e o destino do **valor remoto** que traz o HLC adiantado (ele continua vencendo o LWW). Esse último ponto é relevante para a Segurança: um dispositivo com relógio adiantado, ou um registro forjado por alguém com a VK, vence todas as escritas honestas até o relógio real alcançá-lo.

### 5.3 Dots

- Cada escrita local DEVE receber um dot `(device, seq)`, em que `device` é o `DeviceId` local `[ADR-003]`.
- *(derivado da regra de cobertura do §5.4)* `seq` cresce estritamente a cada escrita do dispositivo, e o mesmo `(device, seq)` nunca identifica duas escritas diferentes. Sem isso, "o dot está coberto pelo `vv`" deixa de significar "a escrita foi vista".
- O escopo de `seq` (por item ou por dispositivo no cofre inteiro) não está determinado: Q-03. As regras abaixo valem para os dois escopos.
- A durabilidade de `seq` (persistir antes de confirmar a escrita) e o reuso de dot após restauração de backup ou reinstalação estão em Q-04.

### 5.4 Version vectors

- Cada item tem um `vv: DeviceId → contador` `[ADR-003]`.
- *(derivado: o `vv` registra as escritas vistas `[ADR-003]`)* Ao fazer uma escrita local com dot `(d, s)`, o dispositivo atualiza `vv[d] = s` no item.
- **Cobertura:** um dot `(d, s)` está **coberto** por um `vv` quando `vv[d] ≥ s` (dispositivo ausente equivale a 0). É a leitura do Documento Principal ("o dot não está contido no `vv` do outro") `[DP: Relógio e merge, regra 3]`.
- **Merge do `vv`:** `vv = max(vv_A, vv_B)` ponto a ponto `[ADR-003]` `[DP: Relógio e merge, regra 2]`.
- **Dominância (usada no push):** `vv_A` domina `vv_B` quando `vv_A[d] ≥ vv_B[d]` para todo `d`. A definição operacional de "estado dominado pelo remoto" está em Q-10.

## 6. Merge

`merge(A, B)` recebe duas versões do **mesmo** registro (`A.id == B.id`) e devolve o registro fundido e a lista de conflitos detectados. DEVE ser puro (sem I/O, sem relógio, sem aleatoriedade), comutativo, associativo e idempotente `[ADR-003]` `[plan]`. O resultado DEVE ser idêntico em bytes, depois de serializado, em todas as réplicas que fundirem o mesmo conjunto de versões `[spec RNF-07]`.

Para cada valor versionado (cada chave de `fields`, `parent`, `tags`, cada chave de `attachments`, `trashed`):

1. **Vencedor:** vence o lado com o maior `at` (HLC) `[ADR-003]` `[DP: Relógio e merge, regra 1]`. Chave presente só de um lado: esse lado vence (ver Q-08 sobre remoção de campo).
2. **Conflito:** se os dois lados têm valores com dots diferentes, há conflito quando o dot de A **não** está coberto por `B.vv` **e** o dot de B **não** está coberto por `A.vv` `[ADR-003]` (§7).
3. **Sobrescrita sequencial:** se um dos dots está coberto pelo `vv` do outro lado, não há conflito; o valor de HLC maior simplesmente vence `[DP: Relógio e merge, regra 3]`.

Depois, por registro:

4. `vv = max ponto a ponto` (§5.4).
5. `tombstone`, `history` e `ext`: §8.2, §9, Q-06, Q-09, Q-12.
6. Chaves CBOR desconhecidas (inclusive o `checkpoint` reservado de `meta.rec`), quando as duas versões trazem valores diferentes: `format-v0.md` QA-13. Sem essa regra, o merge não é determinístico para registros com campos de versões futuras.

Observação: dois valores com o mesmo HLC e conteúdo diferente só podem surgir de reuso de dot/HLC ou de registro forjado; o tratamento é Q-05.

## 7. Conflitos

- Num conflito (§6, passo 2), o valor **perdedor** (o de HLC menor) DEVE ir para `history` com a marca `conflict`, e o item DEVE ficar marcado para "revisar conflito" na UI `[ADR-003]` `[DP: Relógio e merge, regra 3]`.
- Perdedores de conflito NÃO DEVEM ser podados automaticamente enquanto o conflito não for revisado `[DP: Histórico]`.
- Sobrescrita sequencial NÃO é conflito `[DP: Relógio e merge]` `[spec H10]`.
- Edição concorrente com exclusão: ver §8.2.
- **Convergência da marca `conflict`:** o conflito só é visível para a réplica que funde as duas versões concorrentes. Uma terceira réplica que recebe o registro já fundido vê o dot perdedor coberto pelo `vv` e não detecta nada. Por isso a marca de conflito só converge se ela viajar no próprio registro (em `history`) e se o merge de `history` for determinístico. Essa regra não está determinada: Q-06 (**lacuna mais séria desta spec**).
- A forma de "resolver" um conflito (o usuário escolhe um valor) e como a resolução retira a marca em todas as réplicas não estão determinadas: Q-07.
- Eventos e relatórios de conflito expostos pelo `vault-engine` NÃO DEVEM conter valores de campo, só identificadores (`id`, `FieldKey`) `[spec RS-07]`.

## 8. Lixeira e exclusão

### 8.1 Lixeira

- Mandar um item para a lixeira é uma escrita `trashed = true`, reversível, com merge LWW como qualquer valor versionado `[DP: Exclusões e tombstones]`. Equivale à Recycle Bin do KDBX.

### 8.2 Tombstones (exclusão definitiva)

- Excluir definitivamente grava `tombstone = Hlc` (o HLC da exclusão) e **apaga os campos**. O registro continua existindo, vazio `[DP: Exclusões e tombstones]`.
- **Edição vence exclusão** `[ADR-003]`: se algum valor versionado do item tem HLC **maior** que o `tombstone`, o item ressuscita `[DP: Exclusões e tombstones]`.
- Tensão a registrar: a regra do Documento Principal compara HLC, não concorrência por `vv`. Uma edição **concorrente** com a exclusão, mas com HLC menor (por exemplo, relógio atrasado), **perde** e é apagada, o que contraria a leitura literal de "edição vence exclusão concorrente" em `[spec H10]`. Além disso, apagar os campos de um lado e recebê-los de outro com HLC menor exige dizer o que sobra. Q-09.
- O merge de dois tombstones, o estado exato de um item ressuscitado (quais campos voltam) e o efeito da exclusão de um **grupo** sobre os itens filhos não estão determinados: Q-09.

## 9. Histórico

Regras aceitas `[DP: Histórico]`:
- Cada item guarda as últimas *N* versões (configurável) dentro do próprio registro cifrado.
- Perdedores de conflito nunca são podados antes da revisão (§7).
- Acima de um limite de tamanho do registro, o histórico antigo vai para um blob.

Não determinados (Q-06): como `history` de duas réplicas se funde (união com deduplicação, ordem canônica), se *N* é do cofre ou do dispositivo (se for do dispositivo, a poda diverge entre réplicas e quebra a convergência), o limite de tamanho e a identificação/merge do blob de transbordo.

## 10. GC de tombstones e rebase

### 10.1 GC

Regras aceitas `[ADR-003]` `[DP: Exclusões e tombstones]`:
- Um tombstone PODE ser removido fisicamente quando tem mais de *N* dias (padrão de **90**) **e** todos os dispositivos ativos do registro de dispositivos já o viram.
- O `meta.rec` guarda o `gc_horizon`.

Não determinados (Q-11): como se prova que "todos os dispositivos ativos viram" (não há, nas fontes, um registro por dispositivo de até onde ele sincronizou), o que é dispositivo "ativo", o tipo do `gc_horizon` (HLC, data) e quem o avança, e como `meta.rec`, escrito por vários dispositivos, é fundido. Também não está determinado se a "idade" de *N* dias usa o `wall_ms` do tombstone (vulnerável a relógio) ou outra referência.

### 10.2 Rebase de dispositivo atrasado

Regras aceitas `[ADR-003]` `[DP: Exclusões e tombstones]`:
- Um dispositivo cujo último sync é **anterior ao `gc_horizon`** DEVE fazer um **rebase**.
- No rebase, o dispositivo descarta os itens locais que **já tinham sido sincronizados** (constam no estado de sync local) e **não existem mais no remoto**, em vez de ressuscitá-los.
- Itens criados offline e **nunca enviados** DEVEM ser preservados e sobem normalmente.

Não determinados (Q-11): como medir "último sync" (por dispositivo ou por endpoint; em que relógio), o destino de **edições offline** feitas em itens já sincronizados que sumiram do remoto (são "itens já sincronizados", mas carregam dado novo) e o comportamento fora do rebase quando um registro conhecido some do endpoint.

Ponto para a Segurança: o rebase descarta dado local com base na **ausência** de arquivos no endpoint, que é não confiável. Um host que omite registros pode induzir descarte. Ver §14.

> **Regra sob revisão.** A regra de rebase acima (ADR-003, aceita) está sob revisão pela **ADR-012** (status **proposto**: evidência autenticada `gc_collected`, reenvio sem evidência, quarentena local; ver Q-11). Enquanto a ADR-012 não for decidida pelo usuário, a tarefa **C-053** (GC e rebase) está **bloqueada**: não se implementa nem a regra atual nem a proposta.

## 11. Layout de rede (referência)

O layout canônico de rede é o **bundle** `[ADR-004]`:

```text
<cofre>.lmv/
├─ header                 # magic, versão, vault_id, KDF, key slots, MAC
├─ meta.rec               # nome, config, registro de dispositivos, gc_horizon, checkpoint reservado
├─ groups/<id>.rec
├─ items/<aa>/<id>.rec    # sharding pelos 2 primeiros hex do id
└─ blobs/<hmac>.blob      # anexos imutáveis
```

- Há **um arquivo por item**, compartilhado por todos os dispositivos. Quem edita o item `X` reescreve só `items/xx/X.rec`, já com o merge feito. NÃO DEVE haver cópias por dispositivo nem arquivos de conflito `[DP: Layout físico]`.
- O formato **packed** serve para uso local, pendrive e backup e contém os mesmos registros `[ADR-004]`. Ele **não** é um layout de sync em rede nesta versão.
- Nomes, extensões provisórias (`.lmv`, `.lmp`) e o conteúdo de cada arquivo estão em `format-v0.md`.

## 12. Protocolo pull/push

O protocolo roda sobre o port `BlobStore` com, no mínimo, listar (caminho, etag), ler, gravar condicionalmente, apagar e sondar o header `[plan]`. A assinatura exata é do contrato do `vault-store`, não desta spec.

### 12.1 Edição local

1. A edição gera escrita(s) com HLC (§5.1) e dot (§5.3), atualiza o `vv` do item (§5.4) e grava o registro na réplica local.
2. O registro é marcado **dirty** `[DP: Algoritmo de sync]` `[DP: Endpoints, sondagem e failover]`.

### 12.2 Pull

`[DP: Algoritmo de sync]`:
1. Listar os registros do endpoint com ETag (ou mtime).
2. Comparar com o estado de sync local (`caminho → etag`).
3. Baixar **só** os registros cujo etag mudou ou que são novos `[spec RNF-04]`.
4. Validar (§13), decifrar e fazer `merge` (§6) com a versão local.
5. Atualizar a réplica local e o estado de sync.

O Documento Principal fala em listar `items/`. A listagem de `groups/`, `meta.rec`, `blobs/` e `header`, a ordem entre eles e o uso de mtime quando não há ETag estão em Q-10.

### 12.3 Push

`[DP: Algoritmo de sync]`:
1. Sobem os registros locais cujo estado **não é dominado** pelo remoto (Q-10 define "dominado"), em especial os dirty.
2. Onde o transporte oferece escrita condicional, a escrita DEVE ser **condicional** ao etag visto no pull (If-Match no WebDAV). Em pasta, sem CAS, vale o §12.4.
3. Se a condição falhar (no WebDAV, HTTP 412): baixar de novo, refazer o merge e reenviar.
4. Em sucesso, registrar o novo etag no estado de sync e tirar a marca dirty.

**Robustez** `[DP: Algoritmo de sync]` `[plan, Riscos]`: mesmo que uma escrita se perca numa corrida (armazenamento sem CAS), o próximo sync percebe que o local ainda é mais novo e reenvia. O sistema é **eventualmente correto**.

Registros novos (sem etag conhecido) usam criação condicional `If-None-Match: *` no WebDAV `[plan]`. Blobs de anexo são imutáveis e endereçados por conteúdo `[ADR-005]`; a ordem "blob antes do registro que o referencia" e o GC de blobs órfãos estão em Q-10.

### 12.4 Transporte pasta (local ou montada)

`[DP: Algoritmo de sync]` `[DP: Endpoints, sondagem e failover, tabela de transportes]`:
- Sem CAS nativo: o cliente DEVE gravar num arquivo temporário, fazer `rename` atômico sobre o destino e **reler** para conferir.
- Em pastas sincronizadas por terceiros (Syncthing, Dropbox etc.), o cliente DEVE detectar **cópias de conflito** (`*.sync-conflict*`, "conflicted copy"), fazer o merge delas no registro canônico e **apagá-las**, para que nenhum arquivo duplicado permaneça.

Não determinados (Q-10): o nome e o local do temporário (outros clientes e o sincronizador de terceiros não podem tratá-lo como registro), a lista exata de padrões de cópia de conflito, como associar uma cópia ao registro canônico (o nome vem do sincronizador, não confiável) e o que serve de "etag" numa pasta.

### 12.5 Transporte WebDAV

`[ADR-004]` `[DP: Endpoints, sondagem e failover]`:
- Escrita condicional com ETag e If-Match; resposta 412 dispara o ciclo do §12.3, passo 3.
- TLS obrigatório em endpoint remoto; a verificação de certificado NÃO DEVE ser desligada `[spec RS-10]`. O que conta como "remoto" (inclusive se a LAN é remota) não está definido nas fontes aceitas: depende da **ADR-013** (status proposto; threat-model L-10). O contrato do engine adota hoje a posição conservadora (engine-api PR6).
- Listagem por PROPFIND (Depth 1 por shard) `[plan]`.

### 12.6 Header

O `header` não é um registro com merge (não tem `vv`). A sondagem o lê (§12.7). Como uma troca de senha, que reescreve o slot no header `[DP: Criptografia]`, se propaga e como duas trocas concorrentes se resolvem não está determinado: Q-14.

### 12.7 Sondagem, seleção de endpoint e modos

`[ADR-004]` `[DP: Endpoints, sondagem e failover]`:
- Os endpoints ficam no **perfil do cofre**, que vive no dispositivo, não no cofre. Credenciais de endpoint vêm do chaveiro do SO e nunca são gravadas no cofre `[spec RF-15]`.
- **Sondagem em paralelo** (estilo *happy eyeballs*) com timeouts por escopo: LAN de **aproximadamente 300 ms**, nuvem de **aproximadamente 2 s**.
- Entre os endpoints que respondem, ganha o de **menor prioridade numérica**.
- A sondagem DEVE conferir o `vault_id` no `header`, para não sincronizar com o cofre errado.
- **Modos por endpoint:**
  - `failover`: só é usado se os anteriores falharem;
  - `espelho`: o cliente também replica para ele em segundo plano. Espelhar é seguro porque o merge converge.
- **Offline:** todas as edições vão para a réplica local, marcadas dirty, e sobem quando algum endpoint voltar.

Não determinados (Q-15): o comportamento quando o `vault_id` diverge ou o header não valida, se o estado de sync (`caminho → etag`) é mantido **por endpoint** (necessário em espelho e failover, já que etags não são comparáveis entre endpoints), o tratamento de falha de um espelho, e se os timeouts são fixos ou configuráveis.

Observação para a Segurança: antes do desbloqueio, o MAC do header não pode ser verificado (a chave do MAC vem da VK, `[ADR-005]`). Um `vault_id` igual na sondagem identifica o cofre, mas **não autentica** o endpoint.

## 13. Validação de dados remotos

Todo dado do endpoint é não confiável `[spec RS-08]`. Antes de usar um registro remoto, a implementação DEVE:

1. Limitar o tamanho do arquivo baixado e os tamanhos e contagens após decodificar (tamanho de `vv`, número de campos, de entradas de histórico, de dispositivos), sem `unwrap` e sem pânico atravessando a API `[spec RS-08]`. Os valores dos limites são de `format-v0.md` ou Q-16.
2. Autenticar e decifrar o envelope com o AAD de `format-v0.md`, que amarra `vault_id` e `record_id` `[ADR-005]` `[spec RS-03]`. *(derivado do AAD)* O `id` do registro confere com o do caminho de onde ele foi lido; a checagem exata depende de `format-v0.md`.
3. Rejeitar estados internamente incoerentes. Candidatos (Q-16): dot de um valor versionado **não** coberto pelo `vv` do próprio registro; `HLC.device` diferente de `dot.device`; `DeviceId` fora do registro de dispositivos; `seq` ou `wall_ms` absurdos.
4. Nunca regredir `[spec RS-11]` `[DP: Escopo e modelo de ameaças]`: um endpoint servindo uma versão antiga de um registro não pode fazer a réplica local voltar atrás. **Propriedade exigida:** o resultado do merge domina a versão local anterior (o merge é um *join*). Isso vale por construção para valores versionados e `vv`. Para `history`, tombstone e `ext`, depende de Q-06, Q-09 e Q-12. As exceções são o GC e o rebase (§10), que removem estado por desenho.
5. Não registrar em log, `Debug`, `Display`, mensagem de erro nem evento qualquer conteúdo decifrado, e o etag ou caminho só quando não identificar o conteúdo `[spec RS-07]`.
6. Validar a **listagem** antes de usá-la `[spec RS-08]`: todo nome vindo do endpoint é conferido contra os padrões exatos de `format-v0.md` §10.1 antes de virar caminho na réplica local (sem `..`, separadores extras ou caracteres fora do padrão); a resposta de PROPFIND tem limites de tamanho, profundidade XML e número de entradas antes de ser interpretada; e **cópias de conflito de terceiros** (§12.4) que falham na autenticação não são fundidas. Os valores dos limites e a política para essas cópias (apagar, ignorar ou isolar) não estão determinados: Q-10 e Q-16 (threat-model L-08, L-18).
7. Envelope com `env_version` desconhecido (`format-v0.md` §11, regra [S]: nunca substitui o registro local conhecido; leitura → `Unsupported`). No protocolo, *(parecer da Segurança registrado; tensão com migração em Q-16)*: (a) o objeto NÃO É propagado a espelhos nem a outros endpoints; (b) o registro local conhecido continua sendo reenviado normalmente pelo push, porque não é considerado dominado pelo objeto desconhecido (threat-model T-58).

*(recomendação, ver Q-16)* Uma falha de validação deveria ser tratada como registro corrompido daquele endpoint, sem sobrescrever a versão local. Se esse registro deve ser reenviado a partir da versão local está em Q-16.

## 14. Considerações de segurança

Para revisão da Segurança (resumo; detalhes no modelo de ameaças):

- **Omissão pelo host.** Um host pode omitir registros novos para um dispositivo que nunca os viu. Fica sem mitigação até o checkpoint assinado da F7 `[DP: Questões em aberto]`.
- **Rebase dirigido pelo host.** O rebase (§10.2) apaga itens locais já sincronizados que sumiram do remoto. Um host malicioso ou um espelho atrasado/defeituoso que omite arquivos pode provocar descarte. Também não está definido se ele dispara fora do rebase (Q-11). Propostas do parecer da Segurança registradas em Q-11, não decididas: evidência autenticada `gc_collected` para o rebase e reenvio do registro que some fora do rebase.
- **Rollback do header.** O host pode servir um header antigo e autêntico com slots já trocados (threat-model T-56). Proposta de `header_epoch` registrada em Q-14, não decidida.
- **`env_version` desconhecido.** Ver `format-v0.md` §11, §13 item 7 e Q-16 (threat-model T-58).
- **Espelho atrasado e GC.** O GC exige que todos os **dispositivos** tenham visto o tombstone, mas não fala de **endpoints**. Um espelho que ficou fora do ar além do horizonte ainda guarda o registro antigo; ao voltar, pode ressuscitar um item cujo tombstone já foi coletado (Q-11, Q-15).
- **Relógio adiantado.** O limite `L` protege o HLC local, mas não está decidido o que acontece com o valor remoto adiantado, que continua vencendo o LWW (§5.2, Q-01).
- **Reuso de dot.** Restaurar a réplica local de um backup ou reinstalar sem novo `DeviceId` pode reusar `seq` e mascarar conflitos (Q-04).
- **Registro forjado.** Quem tem a VK (qualquer dispositivo da pessoa) consegue gravar HLC, dots e `vv` arbitrários. A validação do §13 só reduz o efeito de bugs e corrupção, não de um dispositivo comprometido (fora de escopo).
- **Sondagem sem autenticação.** `vault_id` não autentica o endpoint antes do desbloqueio (§12.7).
- **Metadados.** O host vê quantidade de registros, tamanhos com padding e o horário das mudanças `[DP: Layout físico]`. Sync em segundo plano e espelho aumentam a frequência observável.
- **Arquivos de terceiros.** Cópias de conflito e temporários na pasta têm nome escolhido por software de terceiros; o conteúdo é validado como qualquer registro remoto (§13).

## 15. Propriedades exigidas e testes

- `merge` comutativo, associativo e idempotente `[ADR-003]`.
- **Convergência com N réplicas e ordens aleatórias** (teste de propriedade obrigatório da F4) `[spec §9]`.
- Simulações exigidas `[plan, §5]`: relógio adiantado, escrita perdida, 412, endpoint servindo estado antigo.
- *(recomendação do Arquiteto)* Publicar vetores de teste de merge em `spec/vectors/` junto com esta spec, no formato que for definido com `format-v0.md`, segue o princípio de "spec antes do código, com vetores" `[DP: Visão e princípios]`.

## 16. Questões em aberto

Cada item lista opções e, quando há, uma **recomendação do Arquiteto (não normativa)**. Nada daqui pode ser implementado antes de uma decisão registrada (ADR ou atualização desta spec aprovada). A linha **Bloqueia** de cada questão lista as tarefas que não podem começar antes da decisão. ADR-011, ADR-012 e ADR-013 (status **proposto**) aparecem como destino proposto, nunca como decisão.

**Q-01. Regras exatas do HLC e do limite de drift.** **Bloqueia:** C-030, C-057.
- Valor padrão de `L` e se é do cofre (`meta.rec`) ou do dispositivo.
- Regra de avanço em escrita local e em recebimento (ex.: algoritmo de Kulkarni et al.: `wall = max(local_wall, phys, remoto_wall)`, contador zera quando `wall` avança).
- Overflow do `counter` (`u32`) e época de `wall_ms` (recomendação: época Unix).
- *Proposta do parecer da Segurança, não decidida:* alinhar as faixas de `Hlc` e `Dot` entre esta spec e `format-v0.md` §9.1 (que codifica tudo como `uint`): `counter` ≤ `u32::MAX`, `seq` ≤ `u64::MAX` (as larguras do esboço do Documento Principal, l.192–193; ver Q-03), e valor fora da faixa tratado como registro inválido (§13, Q-16).
- O que fazer com um valor remoto cujo `wall_ms` passa de `relógio_local + L`: aceitar e só avisar; aceitar sem deixar o HLC local acompanhar (o que pode fazer escritas locais seguintes perderem para ele); ou colocar o registro em quarentena.
- Recomendação: aceitar o valor (a convergência exige que todas as réplicas apliquem a mesma função de merge, sem depender do relógio local), emitir `ClockSkew` e limitar só o HLC local; definir `L` padrão no cofre. Um merge que dependa do relógio local deixa de ser determinístico.

**Q-02. `DeviceId` e entrada de dispositivo.** **Bloqueia:** C-030, C-059. Tamanho (*proposta do parecer da Segurança, não decidida:* largura fixa de 16 bytes, unificada com `format-v0.md` QA-14 e o contrato do engine §3.2), geração (aleatório de 128 bits?) e ordenação para desempate do HLC (recomendação: ordem lexicográfica dos bytes). Ligado a `format-v0.md` e ao registro em `meta.rec`. Também não está nesta spec o **sync inicial** de um dispositivo novo (`vault_join`, `[spec H14]`): como ele baixa tudo, cria o estado de sync, obtém `DeviceId` e se registra em `meta.rec` sem conflitar com outro registro concorrente.

**Q-03. Escopo do `seq` do dot.** **Bloqueia:** C-030, C-034.
- (a) Por dispositivo no cofre inteiro: um contador por dispositivo, mais simples de persistir.
- (b) Por item: `vv` menor, mas exige contador por item e por dispositivo.
- Recomendação: (a), com persistência durável antes de confirmar a escrita.
- Largura de `seq`: o esboço do Documento Principal (§Modelo de dados, l.192: `struct Dot { device: DeviceId, seq: u64 }`) usa `u64`, o mesmo valor da proposta do parecer da Segurança registrada em Q-01. Esta spec adota `u64` como largura lógica de `seq` no mesmo grau em que já adota `counter: u32` (§5.1); a rejeição de valor fora da faixa segue proposta (Q-01).

**Q-04. Durabilidade de `seq` e reuso de dot após restauração de backup, clonagem da réplica local ou reinstalação.** **Bloqueia:** C-030, C-034. (Threat-model T-63.) Recomendação: persistir `seq` de forma durável antes de confirmar a escrita. Opções para o reuso: novo `DeviceId` a cada abertura de uma réplica restaurada; ou um "epoch" no dispositivo. Recomendação: novo `DeviceId` sempre que a réplica local não puder provar que é a mesma (o custo é um `vv` maior).

**Q-05. HLCs iguais com valores diferentes.** **Bloqueia:** C-050. Só deveria ocorrer por reuso de dot/HLC ou registro forjado. Opções: desempate determinístico por bytes do valor serializado e registro como conflito; ou rejeitar o registro.

**Q-06. Merge de `history` (lacuna mais séria).** **Bloqueia:** C-030, C-034, C-050. Destino proposto: ADR-012.
- Identidade de uma entrada (por dot do valor?), união com deduplicação, ordem canônica e regra de poda que dê o mesmo resultado em todas as réplicas.
- Se *N* é do cofre (`meta.rec`) ou do dispositivo. Se for do dispositivo, a poda diverge e quebra a convergência.
- Como a marca `conflict` e o selo "revisar conflito" viajam no registro para que uma terceira réplica também os veja.
- Limite de tamanho que dispara o transbordo para blob e como dois blobs de histórico se fundem.
- Recomendação: entradas identificadas pelo dot, união por dot, ordem por HLC, *N* no `meta.rec`, e perdedores com `conflict` contados fora de *N* até a revisão.

**Q-07. Resolução de conflito.** **Bloqueia:** C-057. Se resolver é uma escrita nova (novo HLC e dot, o que já faz o valor escolhido vencer) e como a marca "revisado" se propaga e converge (por exemplo, um valor versionado na própria entrada de histórico).

**Q-08. Remoção de um campo ou anexo.** **Bloqueia:** C-034, C-050. Remover um campo precisa de um valor versionado "ausente" (lápide de campo); sem isso, o lado que ainda tem a chave a traz de volta. O Documento Principal só prevê `Option<BlobRef>` para anexos. Recomendação: tratar remoção de campo como escrita de valor ausente com HLC e dot.

**Q-09. Tombstones.** **Bloqueia:** C-050, C-053. Destino proposto: ADR-012.
- "Edição vence" por HLC maior (texto do Documento Principal) ou por concorrência via `vv` (leitura de `[spec H10]`). Por HLC, uma edição concorrente com relógio atrasado é apagada.
- Merge de dois tombstones (máximo dos HLC?).
- Ao ressuscitar, quais valores voltam: só os de HLC maior que o tombstone, ou todos os que o lado editor tinha? Os campos apagados no lado excluidor não podem voltar dele.
- Se o tombstone precisa de dot próprio e entra no `vv`.
- Exclusão de grupo: o que acontece com itens e subgrupos filhos, e item cujo `parent` aponta para grupo inexistente.
- Recomendação: decidir "edição concorrente vence" por `vv` (o dot da edição não coberto pelo `vv` de quem excluiu), em linha com o princípio "perder dado é pior que ressuscitar"; levar à decisão do usuário porque muda a regra escrita.

**Q-10. Detalhes do pull/push.** **Bloqueia:** C-052, C-054, C-055.
- Definição de "estado não dominado pelo remoto" (comparação de `vv` do registro inteiro?).
- Ordem e escopo da listagem: `header`, `meta.rec`, `groups/`, `items/<aa>/`, `blobs/`.
- O que é "etag" numa pasta (mtime + tamanho? hash?) e como lidar com mtime de baixa resolução.
- Blobs: enviar antes do registro que os referencia; GC de blobs órfãos; verificação do HMAC do conteúdo baixado.
- Temporários na pasta: nome, local e limpeza de restos de uma gravação interrompida.
- Padrões exatos de cópias de conflito de terceiros e como associá-las ao registro canônico.

**Q-11. GC e rebase.** **Bloqueia:** C-052, C-053. Destino proposto: ADR-012.
- Como cada dispositivo registra até onde já sincronizou (por exemplo, um "visto até" por dispositivo em `meta.rec`) para provar que "todos viram".
- O que é dispositivo "ativo" e como um dispositivo perdido deixa de bloquear o GC.
- Tipo, valor e quem avança o `gc_horizon`; referência de tempo dos 90 dias.
- Merge do `meta.rec` (registro de dispositivos, `gc_horizon`, config).
- "Último sync" do dispositivo: por endpoint ou global.
- Edições offline num item já sincronizado que sumiu do remoto durante o rebase.
- Fora do rebase: registro conhecido (no estado de sync) que some do endpoint. Reenviar (o local não é dominado) ou apagar?
- Endpoints espelho que perderam o GC (§14).
- *Proposta do parecer da Segurança, não decidida:* o rebase só descarta um item local já sincronizado se houver **evidência autenticada** de que ele foi coletado, por exemplo uma marca `gc_collected` (conjunto de IDs coletados, ou faixa por `gc_horizon`) dentro de um registro cifrado como `meta.rec`; a **ausência** do arquivo no endpoint, sozinha, nunca basta. Visa a omissão dirigida pelo host (§14, threat-model T-16/L-07). Codificação, crescimento do conjunto e merge ficam com esta questão e com `format-v0.md` §9.5 (onde o campo aparece como proposta, sem número de chave).
- *Proposta do parecer da Segurança, não decidida:* cada entrada de `gc_collected` fica retida por **no mínimo 2 × `gc_min_age_days`** (180 dias com o padrão de 90).
- *Proposta do parecer da Segurança, não decidida:* tudo o que o rebase descartaria vai antes para uma **quarentena local** (fora do conjunto sincronizado, nunca enviada a endpoint), de onde o usuário pode restaurar. Prazo de limpeza e forma de exposição pelo engine ficam com esta questão.
- *Proposta do parecer da Segurança, não decidida:* fora do rebase, quando um registro conhecido (no estado de sync) some do endpoint sem tombstone, a réplica o **reenvia** a partir da versão local, em vez de apagá-lo (threat-model T-15/L-06).

**Q-12. Merge de `ext`.** **Bloqueia:** C-050, C-041, C-042. Mapa de passthrough (dados desconhecidos e extras KDBX). Sem versionamento, o merge de chaves divergentes não é determinado. Opções: LWW por chave com HLC (exige mudar o modelo); tratar `ext` como parte de um valor versionado do item; união com desempate por bytes. Questão vizinha, mas separada: o merge de **chaves CBOR desconhecidas** e do `checkpoint` reservado de `meta.rec` é `format-v0.md` QA-13 (destino proposto: ADR-011, que não decide esta Q-12).

**Q-13. Mudança de `kind`.** **Bloqueia:** C-050. Se `kind` é imutável ou versionado.

**Q-14. Propagação do header.** **Bloqueia:** C-034, C-052, C-056. Destino proposto: ADR-011 (QA-3) e ADR-012. Troca de senha ou novo slot reescreve o header; como isso chega aos outros endpoints e dispositivos, e o que fazer com duas trocas concorrentes (o header não tem `vv`). Recomendação: tratar o header como registro com escrita condicional e conflito explícito para o usuário, nunca merge silencioso de slots.
- *Proposta do parecer da Segurança, não decidida:* um `header_epoch` (contador monotônico coberto pelo MAC do header, incrementado a cada troca de senha, regeneração de recovery ou mudança de slot), com a réplica local lembrando o maior epoch já visto e recusando header de epoch menor. Mira o rollback do header e a ressurreição de slot revogado (threat-model T-56/L-24). Não resolve cópias antigas já em poder do atacante (T-31). Onde o campo fica (proposto: chave 3 do corpo do header, `format-v0.md` §4.2) fica com esta questão e com format QA-3.
- *Proposta do parecer da Segurança, não decidida:* **epoch igual com bytes diferentes é conflito explícito** (por exemplo, duas trocas de senha concorrentes), apresentado ao usuário, nunca merge silencioso de slots.

**Q-15. Endpoints.** **Bloqueia:** C-056, C-059.
- Ação quando o `vault_id` diverge ou o header não valida depois do desbloqueio (recusar e avisar?).
- Estado de sync por endpoint (necessário em espelho/failover).
- Política de erro e repetição de um espelho que falha.
- Timeouts fixos ou configuráveis no perfil.

**Q-16. Limites e validação.** **Bloqueia:** C-031, C-052. Valores máximos de tamanho de registro, entradas de `vv`, campos, histórico e dispositivos; lista final das checagens de coerência do §13, item 3; e se um registro remoto inválido deve ser sobrescrito pela versão local válida. Caso particular já tratado (parecer da Segurança registrado): envelope com `env_version` desconhecido nunca substitui o registro local conhecido e gera `Unsupported` (`format-v0.md` §11); no protocolo, não é propagado a espelhos e o local continua sendo reenviado (§13, item 7). Tensão a decidir aqui: durante uma migração legítima de `env_version`, esse reenvio sobrescreve no endpoint o registro gravado por um cliente mais novo, e os dois clientes podem alternar a versão do arquivo até que todos sejam atualizados.
- Também fica aqui a validação listada no §13, item 6 (caminhos da listagem, limites do XML de PROPFIND, cópias de conflito que falham na autenticação): valores e política exata (threat-model L-08, L-18).

**Q-17. Ciclos de grupos por movimentos concorrentes.** **Bloqueia:** C-050. Dois dispositivos movem grupos de forma concorrente (A para dentro de B num, B para dentro de A noutro); cada `parent` é LWW e válido isoladamente, mas o merge produz um ciclo. Falta regra determinística, igual em todas as réplicas, para quebrar o ciclo (na visão ou com escrita), e o efeito sobre itens dos grupos envolvidos. Hoje o contrato do engine só define uma visão sem ciclos, sem escrita automática (engine-api G3, Q-07). Opções: na visão, ignorar o `parent` de menor HLC do ciclo (sem escrita); gravar uma correção automática (gera escritas concorrentes); recusar no merge (impossível sem quebrar a convergência). Sem recomendação: depende de Q-09 (exclusão de grupos).
