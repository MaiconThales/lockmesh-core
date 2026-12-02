//! Modelo de tokens (árvore de grupos e folhas tipadas) e sua construção a
//! partir do JSON DTCG.
//!
//! Tipos aceitos: `color` (`#RRGGBB`), `dimension` (`<n>px`, inteiro) e
//! `typography` (objeto com `fontFamily`, `fontWeight` 1..=1000 e
//! `fontSize` em px), que vira um grupo com três folhas. Todo o conteúdo vem
//! de `tokens.json` e é validado antes de virar código (nomes, valores,
//! unicidade dos identificadores gerados, chaves `$...` e campos de
//! tipografia sem repetição, token com `$value` sem filhos).

use std::collections::HashSet;

use crate::json::{Json, Parser, get, text};
use crate::naming::{camel, ident_ok, pascal};

/// Peso de fonte mínimo aceito (CSS Fonts 4).
const MIN_WEIGHT: u16 = 1;
/// Peso de fonte máximo aceito (CSS Fonts 4).
const MAX_WEIGHT: u16 = 1000;

/// Valor de uma folha de token, já tipado.
#[derive(Debug, PartialEq)]
pub(crate) enum Val {
    /// Cor `0xRRGGBB` (sem alfa).
    Color(u32),
    /// Dimensão em px.
    Dim(u32),
    /// Peso de fonte, em [`MIN_WEIGHT`]..=[`MAX_WEIGHT`].
    Weight(u16),
    /// Texto (ex.: família de fonte).
    Text(String),
}

/// Nó da árvore de tokens.
#[derive(Debug)]
pub(crate) enum Node {
    /// Grupo de tokens.
    Group {
        /// Nome do grupo (kebab-case).
        name: String,
        /// `$description` (pode estar vazia).
        desc: String,
        /// Filhos, na ordem do JSON.
        kids: Vec<Node>,
    },
    /// Token simples.
    Leaf {
        /// Nome do token (kebab-case).
        name: String,
        /// `$description` (pode estar vazia).
        desc: String,
        /// Valor tipado.
        val: Val,
    },
}

impl Node {
    /// Nome do nó, seja grupo ou folha.
    ///
    /// # Retornos
    /// O nome em kebab-case.
    fn name(&self) -> &str {
        match self {
            Node::Group { name, .. } | Node::Leaf { name, .. } => name,
        }
    }
}

/// Converte `#RRGGBB` em `0xRRGGBB`.
///
/// # Errors
/// `"cor sem '#'"` ou `"cor inválida: ..."` se não for exatamente `#` seguido
/// de 6 dígitos hexadecimais.
fn parse_color(s: &str) -> Result<u32, String> {
    let h = s.strip_prefix('#').ok_or("cor sem '#'")?;
    if h.len() != 6 || !h.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(format!("cor inválida: {s}"));
    }
    u32::from_str_radix(h, 16).map_err(|e| e.to_string())
}

/// Converte `"<n>px"` (só dígitos decimais) em `n`.
///
/// # Errors
/// `"dimensão inválida: ..."` sem o sufixo `px`, com sinal, vazio ou acima de
/// `u32::MAX`.
fn parse_dim(s: &str) -> Result<u32, String> {
    s.strip_suffix("px")
        .filter(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
        .and_then(|n| n.parse().ok())
        .ok_or_else(|| format!("dimensão inválida: {s}"))
}

/// Converte o texto de um peso de fonte em número dentro de 1..=1000.
///
/// # Errors
/// `"peso inválido: ..."` se não for inteiro ou estiver fora da faixa.
fn parse_weight(n: &str) -> Result<u16, String> {
    n.parse::<u16>()
        .ok()
        .filter(|w| (MIN_WEIGHT..=MAX_WEIGHT).contains(w))
        .ok_or_else(|| format!("peso inválido: {n} (esperado {MIN_WEIGHT}..={MAX_WEIGHT})"))
}

/// Rejeita chaves repetidas num objeto JSON.
///
/// O parser preserva todas as ocorrências e [`get`] devolve só a primeira;
/// sem esta checagem, uma segunda ocorrência seria ignorada em silêncio.
///
/// # Argumentos
/// - `name`: caminho do objeto, para a mensagem;
/// - `items`: membros do objeto;
/// - `what`: rótulo da chave na mensagem (ex.: `"metadado"`);
/// - `only_meta`: se `true`, só olha as chaves que começam com `$`.
///
/// # Errors
/// `"<nome>: <what> repetido (<chave>)"` na primeira chave repetida.
fn no_dup_keys(
    name: &str,
    items: &[(String, Json)],
    what: &str,
    only_meta: bool,
) -> Result<(), String> {
    let mut seen = HashSet::new();
    for (k, _) in items {
        if (!only_meta || k.starts_with('$')) && !seen.insert(k.as_str()) {
            return Err(format!("{name}: {what} repetido ({k})"));
        }
    }
    Ok(())
}

/// Constrói a folha (ou o grupo de tipografia) de um token com `$value`.
///
/// # Argumentos
/// - `name`: nome do token;
/// - `desc`: `$description` já extraída;
/// - `items`: membros do objeto do token;
/// - `v`: o `$value`.
///
/// # Errors
/// `"<nome>: ..."` se faltar `$type`, o tipo não for suportado ou o valor for
/// inválido (cor, dimensão, peso, campos de tipografia ausentes), ou
/// `"<nome>: campo de tipografia repetido (<campo>)"` se o objeto de
/// tipografia repetir uma chave.
fn build_leaf(
    name: &str,
    desc: String,
    items: &[(String, Json)],
    v: &Json,
) -> Result<Node, String> {
    let ty = text(get(items, "$type")).ok_or_else(|| format!("{name}: sem $type"))?;
    let at = |e: String| format!("{name}: {e}");
    let leaf = |n: &str, desc: String, val| Node::Leaf {
        name: n.into(),
        desc,
        val,
    };
    match (ty, v) {
        ("color", Json::Str(s)) => Ok(leaf(name, desc, Val::Color(parse_color(s).map_err(at)?))),
        ("dimension", Json::Str(s)) => Ok(leaf(name, desc, Val::Dim(parse_dim(s).map_err(at)?))),
        ("typography", Json::Obj(o)) => {
            no_dup_keys(name, o, "campo de tipografia", false)?;
            let fam = text(get(o, "fontFamily")).ok_or_else(|| at("sem fontFamily".into()))?;
            let w = match get(o, "fontWeight") {
                Some(Json::Num(n)) => parse_weight(n).map_err(at)?,
                _ => return Err(at("sem fontWeight".into())),
            };
            let sz = parse_dim(text(get(o, "fontSize")).unwrap_or("")).map_err(at)?;
            Ok(Node::Group {
                name: name.into(),
                desc,
                kids: vec![
                    leaf("font-family", String::new(), Val::Text(fam.into())),
                    leaf("font-weight", String::new(), Val::Weight(w)),
                    leaf("font-size", String::new(), Val::Dim(sz)),
                ],
            })
        }
        _ => Err(format!("{name}: tipo/valor não suportado ({ty})")),
    }
}

/// Constrói o nó `name` a partir dos membros do objeto JSON.
///
/// Membros com `$` (ex.: `$description`) são metadados; os demais são filhos.
/// Um objeto com `$value` é token (folha) e não pode ter filhos.
///
/// # Errors
/// - `"<nome>: metadado repetido (<chave>)"` se uma chave `$...` aparecer
///   mais de uma vez no objeto (ver [`no_dup_keys`]);
/// - `"<nome>: token com $value não pode ter filhos (<chave>)"` se houver
///   membro sem `$` ao lado de `$value`;
/// - erros de [`build_leaf`];
/// - `"<grupo>.<filho>: esperava objeto"` se um filho não for objeto.
fn build(name: &str, items: &[(String, Json)]) -> Result<Node, String> {
    no_dup_keys(name, items, "metadado", true)?;
    let desc = text(get(items, "$description")).unwrap_or("").to_string();
    if let Some(v) = get(items, "$value") {
        if let Some((k, _)) = items.iter().find(|(k, _)| !k.starts_with('$')) {
            return Err(format!(
                "{name}: token com $value não pode ter filhos ({k})"
            ));
        }
        return build_leaf(name, desc, items, v);
    }
    let mut kids = Vec::new();
    for (k, v) in items {
        if k.starts_with('$') {
            continue;
        }
        match v {
            Json::Obj(o) => kids.push(build(k, o)?),
            _ => return Err(format!("{name}.{k}: esperava objeto")),
        }
    }
    Ok(Node::Group {
        name: name.into(),
        desc,
        kids,
    })
}

/// Valida nomes e unicidade dos identificadores gerados em toda a árvore.
///
/// # Argumentos
/// - `n`: nó a validar;
/// - `path`: caminho kebab do pai (vazio na raiz);
/// - `classes`: nomes de classe Dart (`Lm<Pascal>`) já usados.
///
/// # Errors
/// - erros de [`ident_ok`];
/// - `"<caminho>: identificador repetido ..."` se dois irmãos gerarem o mesmo
///   identificador (`camelCase`), por exemplo chaves JSON duplicadas;
/// - `"<caminho>: classe Dart repetida ..."` se dois grupos gerarem a mesma
///   classe Dart.
fn check_tree(n: &Node, path: &str, classes: &mut HashSet<String>) -> Result<(), String> {
    ident_ok(n.name())?;
    let Node::Group { name, kids, .. } = n else {
        return Ok(());
    };
    let full = if path.is_empty() {
        name.clone()
    } else {
        format!("{path}-{name}")
    };
    if !classes.insert(pascal(&full)) {
        return Err(format!(
            "{full}: classe Dart repetida (Lm{})",
            pascal(&full)
        ));
    }
    let mut seen = HashSet::new();
    for k in kids {
        if !seen.insert(camel(k.name())) {
            return Err(format!("{full}: identificador repetido ({})", k.name()));
        }
        check_tree(k, &full, classes)?;
    }
    Ok(())
}

/// Interpreta o texto de `tokens.json` em grupos de nível raiz.
///
/// # Argumentos
/// - `src`: conteúdo de `tokens.json` (não confiável).
///
/// # Retornos
/// Os grupos de nível raiz, na ordem do arquivo, já validados.
///
/// # Errors
/// - erros do parser JSON ([`Parser::document`]);
/// - `"raiz deve ser objeto"`;
/// - `"(raiz): metadado repetido (<chave>)"` se uma chave `$...` da raiz se
///   repetir;
/// - `"<chave>: esperava objeto"` / `"<chave>: token na raiz não é suportado"`;
/// - `"<chave>: identificador repetido na raiz"` se dois grupos da raiz
///   gerarem o mesmo identificador `camelCase` (inclui chave JSON duplicada);
/// - erros de [`build`] e [`check_tree`].
pub(crate) fn parse_tokens(src: &str) -> Result<Vec<Node>, String> {
    let Json::Obj(items) = Parser::new(src).document()? else {
        return Err("raiz deve ser objeto".into());
    };
    no_dup_keys("(raiz)", &items, "metadado", true)?;
    let mut out = Vec::new();
    let mut classes = HashSet::new();
    let mut seen = HashSet::new();
    for (k, v) in &items {
        if k.starts_with('$') {
            continue;
        }
        let Json::Obj(o) = v else {
            return Err(format!("{k}: esperava objeto"));
        };
        let n = build(k, o)?;
        if matches!(n, Node::Leaf { .. }) {
            return Err(format!("{k}: token na raiz não é suportado (use um grupo)"));
        }
        if !seen.insert(camel(k)) {
            return Err(format!("{k}: identificador repetido na raiz"));
        }
        check_tree(&n, "", &mut classes)?;
        out.push(n);
    }
    Ok(out)
}

#[cfg(test)]
#[allow(clippy::missing_docs_in_private_items)]
mod tests {
    //! Testes da construção e validação da árvore de tokens.

    use super::*;

    /// Monta um documento com um único token `g.x` cujo corpo é `body`.
    fn one(body: &str) -> String {
        format!(r#"{{"g":{{"x":{{{body}}}}}}}"#)
    }

    /// Extrai o valor do peso de fonte de `g.t` num documento de tipografia.
    fn weight_of(w: &str) -> Result<Val, String> {
        let src = format!(
            r#"{{"g":{{"t":{{"$type":"typography","$value":{{"fontFamily":"A","fontWeight":{w},"fontSize":"1px"}}}}}}}}"#
        );
        let t = parse_tokens(&src)?;
        let Node::Group { kids, .. } = &t[0] else {
            panic!("grupo esperado")
        };
        let Node::Group { kids, .. } = &kids[0] else {
            panic!("grupo esperado")
        };
        let Node::Leaf { val, .. } = &kids[1] else {
            panic!("folha esperada")
        };
        Ok(match val {
            Val::Weight(w) => Val::Weight(*w),
            _ => panic!("peso esperado"),
        })
    }

    #[test]
    fn colors() {
        assert_eq!(parse_color("#0A0b0C"), Ok(0x0A0B0C));
        for s in ["#12", "123456", "#12345G", "#1234567"] {
            assert!(parse_color(s).is_err(), "{s}");
        }
    }

    #[test]
    fn dimensions() {
        assert_eq!(parse_dim("8px"), Ok(8));
        for s in ["8", "px", "+5px", "-5px", "x px", "1.5px", "99999999999px"] {
            assert!(parse_dim(s).is_err(), "{s}");
        }
    }

    #[test]
    fn font_weight_range() {
        assert_eq!(weight_of("1"), Ok(Val::Weight(1)));
        assert_eq!(weight_of("1000"), Ok(Val::Weight(1000)));
        for w in ["0", "1001", "99999999999"] {
            assert!(weight_of(w).unwrap_err().contains("peso inválido"), "{w}");
        }
    }

    #[test]
    fn rejects_bad_leaves() {
        for body in [
            r#""$type":"color","$value":1"#,
            r##""$value":"#000000""##,
            r#""$type":"dimension","$value":"8""#,
            r#""$type":"nope","$value":"1""#,
            r#""$type":"typography","$value":{"fontWeight":1,"fontSize":"1px"}"#,
            r#""$type":"typography","$value":{"fontFamily":"A","fontSize":"1px"}"#,
            r#""$type":"typography","$value":{"fontFamily":"A","fontWeight":"1","fontSize":"1px"}"#,
            r#""$type":"typography","$value":{"fontFamily":"A","fontWeight":1}"#,
        ] {
            assert!(parse_tokens(&one(body)).is_err(), "{body}");
        }
        assert!(parse_tokens(r#"{"g":{"x":1}}"#).is_err());
        assert!(parse_tokens(r#"{"g":1}"#).is_err());
    }

    #[test]
    fn rejects_bad_roots() {
        for src in ["1", "\"x\"", "{} x"] {
            assert!(parse_tokens(src).is_err(), "{src}");
        }
        assert!(
            parse_tokens("1")
                .unwrap_err()
                .contains("raiz deve ser objeto")
        );
        let e = parse_tokens(r##"{"x":{"$type":"color","$value":"#000000"}}"##).unwrap_err();
        assert!(e.contains("raiz"), "{e}");
    }

    #[test]
    fn rejects_bad_and_reserved_names() {
        for src in [
            r#"{"A":{}}"#,
            r#"{"a b":{}}"#,
            r#"{"":{}}"#,
            r#"{"a--b":{}}"#,
            r#"{"a-":{}}"#,
            r#"{"type":{}}"#,
            r#"{"g":{"class":{}}}"#,
            r##"{"g":{"new":{"$type":"color","$value":"#000000"}}}"##,
        ] {
            assert!(parse_tokens(src).is_err(), "{src}");
        }
    }

    #[test]
    fn rejects_duplicate_identifiers() {
        let dup_child = r##"{"g":{"x":{"$type":"color","$value":"#000000"},"x":{"$type":"color","$value":"#000000"}}}"##;
        assert!(parse_tokens(dup_child).unwrap_err().contains("repetido"));
        // `a-1` e `a1` viram o mesmo `camelCase` (`a1`).
        let camel_clash = r#"{"g":{"a-1":{},"a1":{}}}"#;
        assert!(parse_tokens(camel_clash).unwrap_err().contains("repetido"));
        assert!(
            parse_tokens(r#"{"g":{},"g":{}}"#)
                .unwrap_err()
                .contains("g: identificador repetido na raiz")
        );
        // `a-b` na raiz e `a` > `b` geram a mesma classe Dart `LmAB`.
        let class_clash = r#"{"a-b":{},"a":{"b":{}}}"#;
        assert!(
            parse_tokens(class_clash)
                .unwrap_err()
                .contains("classe Dart")
        );
    }

    #[test]
    fn rejects_repeated_metadata_keys() {
        let cases = [
            (
                r#"{"$description":"a","$description":"b","g":{}}"#,
                "(raiz): metadado repetido ($description)",
            ),
            (
                r#"{"g":{"$description":"a","$description":"b"}}"#,
                "g: metadado repetido ($description)",
            ),
            (
                r##"{"g":{"x":{"$type":"color","$value":"#000000","$value":"#FFFFFF"}}}"##,
                "x: metadado repetido ($value)",
            ),
            (
                r##"{"g":{"x":{"$type":"color","$type":"dimension","$value":"#000000"}}}"##,
                "x: metadado repetido ($type)",
            ),
            (
                r#"{"g":{"t":{"$type":"typography","$value":{"fontFamily":"A","fontFamily":"B","fontWeight":1,"fontSize":"1px"}}}}"#,
                "t: campo de tipografia repetido (fontFamily)",
            ),
        ];
        for (src, want) in cases {
            let e = parse_tokens(src).unwrap_err();
            assert!(e.contains(want), "{src}: {e}");
        }
    }

    #[test]
    fn rejects_children_next_to_value() {
        let src = r##"{"g":{"x":{"$type":"color","$value":"#000000","y":{"$type":"color","$value":"#000000"}}}}"##;
        let e = parse_tokens(src).unwrap_err();
        assert!(
            e.contains("x: token com $value não pode ter filhos (y)"),
            "{e}"
        );
        // Membro não-objeto ao lado de `$value` também é rejeitado.
        let e = parse_tokens(r##"{"g":{"x":{"$type":"color","$value":"#000000","z":1}}}"##)
            .unwrap_err();
        assert!(e.contains("não pode ter filhos (z)"), "{e}");
    }

    #[test]
    fn skips_metadata_members() {
        let t =
            parse_tokens(r#"{"$description":"r","g":{"$description":"d","$extra":"x"}}"#).unwrap();
        assert_eq!(t.len(), 1);
        assert!(matches!(&t[0], Node::Group { desc, kids, .. } if desc == "d" && kids.is_empty()));
    }
}
