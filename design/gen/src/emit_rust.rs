//! Emissor Rust: gera `crates/vault-tokens/src/generated.rs`.
//!
//! Cada grupo vira `pub mod <snake>` e cada folha vira `pub const <UPPER>`,
//! sempre com `///` (o crate `vault-tokens` exige doc em tudo, RNF-08).
//! Cores saem como `u32` `0xRRGGBB`, dimensões como `f32` em px, pesos como
//! `u16` e textos como `&str`.

use std::fmt::Write as _;

use crate::HEADER;
use crate::naming::{one_line, snake};
use crate::tokens::{Node, Val};

/// Escreve um comentário de doc Rust (`///`) de uma linha.
///
/// # Argumentos
/// - `out`: destino;
/// - `ind`: indentação;
/// - `desc`: `$description` do token (pode estar vazia);
/// - `fallback`: texto usado quando `desc` estiver vazia.
fn rust_doc(out: &mut String, ind: &str, desc: &str, fallback: &str) {
    let d = one_line(desc);
    let d = if d.is_empty() {
        fallback.to_string()
    } else {
        d
    };
    let _ = writeln!(out, "{ind}/// {d}.");
}

/// Gera recursivamente um nó (módulo ou constante) Rust.
///
/// # Argumentos
/// - `out`: destino;
/// - `n`: nó a emitir;
/// - `depth`: nível de aninhamento (define a indentação).
fn rust_node(out: &mut String, n: &Node, depth: usize) {
    let ind = "    ".repeat(depth);
    match n {
        Node::Group { name, desc, kids } => {
            rust_doc(out, &ind, desc, &format!("Grupo `{name}`"));
            let _ = writeln!(out, "{ind}pub mod {} {{", snake(name));
            for k in kids {
                rust_node(out, k, depth + 1);
            }
            let _ = writeln!(out, "{ind}}}");
        }
        Node::Leaf { name, desc, val } => {
            rust_doc(out, &ind, desc, &format!("Token `{name}`"));
            let id = snake(name).to_uppercase();
            let _ = match val {
                Val::Color(c) => writeln!(out, "{ind}pub const {id}: u32 = 0x{c:06X};"),
                Val::Dim(d) => writeln!(out, "{ind}pub const {id}: f32 = {d}.0;"),
                Val::Weight(w) => writeln!(out, "{ind}pub const {id}: u16 = {w};"),
                Val::Text(t) => writeln!(out, "{ind}pub const {id}: &str = {t:?};"),
            };
        }
    }
}

/// Gera o conteúdo completo de `generated.rs`.
///
/// # Argumentos
/// - `root`: grupos de nível raiz.
///
/// # Retornos
/// O texto do arquivo, determinístico para a mesma árvore.
pub(crate) fn gen_rust(root: &[Node]) -> String {
    let mut out =
        format!("//! {HEADER}\n//!\n//! Cores são `0xRRGGBB`; dimensões em px (`f32`).\n\n");
    for (i, n) in root.iter().enumerate() {
        if i > 0 {
            out.push('\n');
        }
        rust_node(&mut out, n, 0);
    }
    out
}

#[cfg(test)]
#[allow(clippy::missing_docs_in_private_items)]
mod tests {
    //! Testes do emissor Rust.

    use super::*;
    use crate::tokens::parse_tokens;

    #[test]
    fn emits_all_value_kinds_with_docs() {
        let src = r##"{"g":{"$description":"G","x":{"$type":"color","$value":"#0A0B0C","$description":"a\nb."},"y":{"$type":"dimension","$value":"8px"},"t":{"$type":"typography","$value":{"fontFamily":"A \"b\"","fontWeight":700,"fontSize":"24px"}}},"h":{}}"##;
        let r = gen_rust(&parse_tokens(src).unwrap());
        assert!(r.starts_with("//! @generated"));
        assert!(r.contains("/// G.\npub mod g {"));
        assert!(r.contains("    /// a b.\n    pub const X: u32 = 0x0A0B0C;"));
        assert!(r.contains("    /// Token `y`.\n    pub const Y: f32 = 8.0;"));
        assert!(r.contains("        pub const FONT_WEIGHT: u16 = 700;"));
        assert!(r.contains(r#"pub const FONT_FAMILY: &str = "A \"b\"";"#));
        assert!(r.contains("}\n\n/// Grupo `h`.\npub mod h {\n}\n"));
    }
}
