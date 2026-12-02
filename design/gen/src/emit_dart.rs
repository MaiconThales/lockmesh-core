//! Emissor Dart: gera `design/dart/lib/lockmesh_tokens.dart` (pacote
//! `lockmesh_tokens`).
//!
//! Cada grupo que tem folhas vira `abstract final class Lm<Pascal do caminho>`
//! (o prefixo `Lm` evita colisão com classes do Flutter) com um
//! `static const` por folha. Cores saem como ARGB `0xFFRRGGBB` (compatível
//! com `Color(int)`), dimensões como `double` em px.

use std::fmt::Write as _;

use crate::HEADER;
use crate::naming::{camel, one_line, pascal};
use crate::tokens::{Node, Val};

/// Escreve um literal de string Dart entre aspas simples.
///
/// Escapa `\`, `'`, `$` (interpolação) e quebras de linha/tabulação.
///
/// # Retornos
/// O literal pronto para o código Dart.
fn dart_str(s: &str) -> String {
    let mut o = String::from("'");
    for c in s.chars() {
        match c {
            '\\' => o.push_str("\\\\"),
            '\'' => o.push_str("\\'"),
            '$' => o.push_str("\\$"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            c => o.push(c),
        }
    }
    o.push('\'');
    o
}

/// Emite o `static const` de uma folha.
///
/// # Argumentos
/// - `out`: destino;
/// - `name`, `desc`, `val`: campos da folha.
fn dart_leaf(out: &mut String, name: &str, desc: &str, val: &Val) {
    let d = one_line(desc);
    let d = if d.is_empty() {
        format!("Token `{name}`")
    } else {
        d
    };
    let id = camel(name);
    let _ = match val {
        Val::Color(c) => writeln!(out, "  /// {d}.\n  static const int {id} = 0xFF{c:06X};"),
        Val::Dim(v) => writeln!(out, "  /// {d}.\n  static const double {id} = {v}.0;"),
        Val::Weight(w) => writeln!(out, "  /// {d}.\n  static const int {id} = {w};"),
        Val::Text(t) => writeln!(
            out,
            "  /// {d}.\n  static const String {id} = {};",
            dart_str(t)
        ),
    };
}

/// Gera recursivamente as classes Dart de um grupo e de seus subgrupos.
///
/// # Argumentos
/// - `out`: destino;
/// - `n`: nó a emitir (folhas soltas são ignoradas aqui; o pai as emite);
/// - `path`: caminho kebab do pai (vazio na raiz).
fn dart_node(out: &mut String, n: &Node, path: &str) {
    let Node::Group { name, desc, kids } = n else {
        return;
    };
    let full = if path.is_empty() {
        name.clone()
    } else {
        format!("{path}-{name}")
    };
    let mut leaves = kids.iter().filter_map(|k| match k {
        Node::Leaf { name, desc, val } => Some((name, desc, val)),
        Node::Group { .. } => None,
    });
    if let Some(first) = leaves.next() {
        let d = one_line(desc);
        let d = if d.is_empty() { name.clone() } else { d };
        let _ = writeln!(out, "/// {d}.");
        let _ = writeln!(out, "abstract final class Lm{} {{", pascal(&full));
        for (name, desc, val) in std::iter::once(first).chain(leaves) {
            dart_leaf(out, name, desc, val);
        }
        let _ = writeln!(out, "}}\n");
    }
    for k in kids {
        dart_node(out, k, &full);
    }
}

/// Gera o conteúdo completo de `lockmesh_tokens.dart`.
///
/// # Argumentos
/// - `root`: grupos de nível raiz.
///
/// # Retornos
/// O texto do arquivo, determinístico, terminado com uma única quebra de linha.
pub(crate) fn gen_dart(root: &[Node]) -> String {
    let mut out = format!(
        "// {HEADER}\n//\n// Cores são ARGB (`0xFFRRGGBB`, compatível com `Color(int)`); dimensões em px.\n\n"
    );
    out.push_str("library;\n\n");
    for n in root {
        dart_node(&mut out, n, "");
    }
    while out.ends_with("\n\n") {
        out.pop();
    }
    out
}

#[cfg(test)]
#[allow(clippy::missing_docs_in_private_items)]
mod tests {
    //! Testes do emissor Dart.

    use super::*;
    use crate::tokens::parse_tokens;

    #[test]
    fn dart_str_escapes() {
        assert_eq!(dart_str("a'b$c\\d\ne\rf\tg"), r"'a\'b\$c\\d\ne\rf\tg'");
    }

    #[test]
    fn emits_classes_and_all_value_kinds() {
        let src = r##"{"c":{"$description":"Cores","x":{"$type":"color","$value":"#0A0B0C"},"y":{"$type":"dimension","$value":"8px","$description":"Y."}},"t":{"s":{"$type":"typography","$value":{"fontFamily":"It's $x","fontWeight":700,"fontSize":"24px"}}}}"##;
        let d = gen_dart(&parse_tokens(src).unwrap());
        assert!(d.starts_with("// @generated"));
        assert!(d.contains("/// Cores.\nabstract final class LmC {"));
        assert!(d.contains("  /// Token `x`.\n  static const int x = 0xFF0A0B0C;"));
        assert!(d.contains("  /// Y.\n  static const double y = 8.0;"));
        assert!(d.contains("/// s.\nabstract final class LmTS {"));
        assert!(d.contains("static const int fontWeight = 700;"));
        assert!(d.contains(r"static const String fontFamily = 'It\'s \$x';"));
        // Grupo sem folhas diretas (`t`) não vira classe.
        assert!(!d.contains("class LmT {"));
        assert!(d.ends_with("}\n") && !d.ends_with("\n\n"));
    }
}
