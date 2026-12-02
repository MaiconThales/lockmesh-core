//! Nomes de tokens: validação e conversão de kebab-case para identificadores
//! Rust (`snake_case`/`UPPER_SNAKE`) e Dart (`camelCase`/`PascalCase`).
//!
//! Invariante: todo nome aceito por [`ident_ok`] vira um identificador válido
//! nas duas linguagens, sem colidir com palavra reservada.

/// Palavras que não podem ser nome de módulo Rust (edição 2024): estritas e
/// reservadas da Rust Reference. Conferido compilando `pub mod <palavra> {}`
/// na toolchain fixada (1.100.1). As fracas (`union`, `raw`, `safe`,
/// `macro_rules`) são identificadores válidos e não entram.
const RUST_RESERVED: &[&str] = &[
    "abstract", "as", "async", "await", "become", "box", "break", "const", "continue", "crate",
    "do", "dyn", "else", "enum", "extern", "false", "final", "fn", "for", "gen", "if", "impl",
    "in", "let", "loop", "macro", "match", "mod", "move", "mut", "override", "priv", "pub", "ref",
    "return", "self", "static", "struct", "super", "trait", "true", "try", "type", "typeof",
    "unsafe", "unsized", "use", "virtual", "where", "while", "yield",
];

/// Palavras rejeitadas como membro Dart (forma `camelCase`). Inclui, de forma
/// conservadora, as reservadas, os identificadores embutidos (*built-in*), as
/// contextuais da especificação Dart 3, os membros de `Object`
/// (`hashCode`, `runtimeType`, `toString`, `noSuchMethod`), que um membro
/// estático não pode sombrear, e os nomes dos tipos de `dart:core` usados no
/// código gerado (`int`, `double`, `num`, `bool`): um membro com esse nome
/// sombrearia o tipo dentro da classe gerada.
const DART_RESERVED: &[&str] = &[
    "abstract",
    "as",
    "assert",
    "async",
    "await",
    "base",
    "bool",
    "break",
    "case",
    "catch",
    "class",
    "const",
    "continue",
    "covariant",
    "default",
    "deferred",
    "do",
    "double",
    "dynamic",
    "else",
    "enum",
    "export",
    "extends",
    "extension",
    "external",
    "factory",
    "false",
    "final",
    "finally",
    "for",
    "get",
    "hashCode",
    "hide",
    "if",
    "implements",
    "import",
    "in",
    "int",
    "interface",
    "is",
    "late",
    "library",
    "mixin",
    "new",
    "noSuchMethod",
    "null",
    "num",
    "of",
    "on",
    "operator",
    "part",
    "required",
    "rethrow",
    "return",
    "runtimeType",
    "sealed",
    "set",
    "show",
    "static",
    "super",
    "switch",
    "sync",
    "this",
    "throw",
    "toString",
    "true",
    "try",
    "type",
    "typedef",
    "var",
    "void",
    "when",
    "while",
    "with",
    "yield",
];

/// Valida um nome de token.
///
/// Gramática aceita: `[a-z][a-z0-9]*(-[a-z0-9]+)*`, ou seja, minúsculas,
/// dígitos e hífens simples entre segmentos (sem `--`, sem hífen inicial ou
/// final). Além disso, a forma `snake_case` não pode ser palavra reservada do
/// Rust ([`RUST_RESERVED`]) e a forma `camelCase` não pode ser reservada do
/// Dart ([`DART_RESERVED`]).
///
/// # Argumentos
/// - `s`: nome em kebab-case, vindo de `tokens.json` (não confiável).
///
/// # Errors
/// - `"nome de token inválido: ..."` se violar a gramática;
/// - `"nome de token reservado em Rust: ..."` / `"... em Dart: ..."` se colidir
///   com palavra reservada.
pub(crate) fn ident_ok(s: &str) -> Result<(), String> {
    let starts_lower = s.as_bytes().first().is_some_and(u8::is_ascii_lowercase);
    let segments_ok = s.split('-').all(|seg| {
        !seg.is_empty()
            && seg
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit())
    });
    if !(starts_lower && segments_ok) {
        return Err(format!("nome de token inválido: {s:?}"));
    }
    if RUST_RESERVED.contains(&snake(s).as_str()) {
        return Err(format!("nome de token reservado em Rust: {s:?}"));
    }
    if DART_RESERVED.contains(&camel(s).as_str()) {
        return Err(format!("nome de token reservado em Dart: {s:?}"));
    }
    Ok(())
}

/// Converte kebab-case em `snake_case` (`a-b` -> `a_b`).
///
/// # Retornos
/// O nome com `-` trocado por `_`.
pub(crate) fn snake(s: &str) -> String {
    s.replace('-', "_")
}

/// Converte kebab-case em `PascalCase` (`a-b` -> `AB`).
///
/// # Retornos
/// Cada segmento com a primeira letra maiúscula, concatenados.
pub(crate) fn pascal(s: &str) -> String {
    s.split('-')
        .map(|p| {
            let mut c = p.chars();
            c.next()
                .map(|f| f.to_ascii_uppercase().to_string() + c.as_str())
                .unwrap_or_default()
        })
        .collect()
}

/// Converte kebab-case em `camelCase` (`a-b` -> `aB`).
///
/// # Retornos
/// Como [`pascal`], mas com a primeira letra minúscula.
pub(crate) fn camel(s: &str) -> String {
    let p = pascal(s);
    let mut c = p.chars();
    c.next()
        .map(|f| f.to_ascii_lowercase().to_string() + c.as_str())
        .unwrap_or_default()
}

/// Normaliza uma descrição para caber numa única linha de comentário.
///
/// Junta todo espaço em branco (inclusive quebras de linha, que poderiam
/// escapar de um `///`) num espaço simples e remove pontos finais, que o
/// emissor recoloca.
///
/// # Retornos
/// A descrição em uma linha, sem `.` no fim.
pub(crate) fn one_line(s: &str) -> String {
    s.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .trim_end_matches('.')
        .to_string()
}

#[cfg(test)]
#[allow(clippy::missing_docs_in_private_items)]
mod tests {
    //! Testes de validação e conversão de nomes.

    use super::*;

    #[test]
    fn case_conversions() {
        assert_eq!(snake("a-b"), "a_b");
        assert_eq!(pascal("a-bc"), "ABc");
        assert_eq!(camel("a-bc"), "aBc");
        assert_eq!(pascal(""), "");
        assert_eq!(camel(""), "");
    }

    #[test]
    fn accepts_valid_names() {
        for n in [
            "a",
            "s4",
            "text-secondary",
            "a1-b2-c3",
            "union",
            "raw",
            "default-x",
        ] {
            assert!(ident_ok(n).is_ok(), "{n}");
        }
    }

    #[test]
    fn rejects_bad_grammar() {
        for n in ["", "A", "1a", "-a", "a-", "a--b", "a_b", "a b", "aB", "é"] {
            assert!(ident_ok(n).unwrap_err().contains("inválido"), "{n}");
        }
    }

    #[test]
    fn rejects_rust_reserved() {
        for n in [
            "type", "mod", "self", "super", "crate", "gen", "fn", "match",
        ] {
            assert!(ident_ok(n).unwrap_err().contains("Rust"), "{n}");
        }
    }

    #[test]
    fn rejects_dart_reserved() {
        for n in [
            "class",
            "new",
            "null",
            "this",
            "var",
            "hash-code",
            "to-string",
            "late",
            "int",
            "double",
            "num",
            "bool",
        ] {
            assert!(ident_ok(n).unwrap_err().contains("Dart"), "{n}");
        }
    }

    #[test]
    fn one_line_collapses_whitespace_and_trailing_dots() {
        assert_eq!(one_line(" a\nb\r\t c.. "), "a b c");
        assert_eq!(one_line(""), "");
    }
}
