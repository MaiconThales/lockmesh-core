# design

Tokens de design do Lockmesh (v0), fonte única para desktop (Iced) e mobile (Flutter).

- `tokens.json`: formato DTCG (`$type`/`$value`); temas em `color.light` e `color.dark`.
- `gen/`: gerador em Rust (só `std`). `cargo run -p lockmesh-tokens-gen` regenera;
  `cargo run -p lockmesh-tokens-gen -- --check` falha se houver diff.
- Saídas geradas (não editar): `crates/vault-tokens/src/generated.rs` e
  `design/dart/lib/lockmesh_tokens.dart` (pacote `lockmesh_tokens`; classes com prefixo `Lm`
  para não colidir com Flutter).

## O que é transcrição e o que é derivação

- Transcrito da prancha "tokens v0": as 10 cores de cada tema, a tipografia, o raio 8, o raio 18,
  o alvo de toque 44 px, o traço de 2 px e os ícones de 16 a 22 px, e `space.unit` (4), que é o
  único valor de espaçamento da prancha.
- Derivado (não transcrito): as faixas de raio 10-12 e 14-16 viraram dois tokens cada
  (`control-sm`/`control`, `card-sm`/`card`, os extremos da faixa); a escala `space.s4..s32`
  vem da regra "múltiplos de 4"; `body` (14) e `body-large` (15) vêm de "14/15";
  `password` (15) e `password-highlight` (20) vêm de "15-20".

## Lacunas pendentes de decisão do usuário

A prancha não traz estes itens; eles foram omitidos de propósito (nada inventado):

1. Elevação e sombras.
2. Durações e curvas de animação.
3. Cor de erro/perigo distinta (hoje só existe aviso/conflito).
4. `lineHeight` da tipografia.
5. Paleta dos quadrados de inicial.
6. Alvo de toque Android de 48 px (a prancha traz só 44 px).
7. Mapeamento para `ThemeData`/`ThemeExtension` no Flutter.
