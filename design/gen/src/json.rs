//! Parser JSON mínimo e defensivo para `design/tokens.json`.
//!
//! Aceita só o subconjunto que o arquivo de tokens usa: objetos (que preservam
//! a ordem dos membros), strings com os escapes `\" \\ / n r t` e inteiros sem
//! sinal. Arrays, `true`/`false`/`null`, números com sinal/fração e escapes
//! `\uXXXX` são rejeitados. A entrada é tratada como não confiável: a
//! profundidade de aninhamento é limitada por [`MAX_DEPTH`] e todo acesso é
//! verificado (nada de indexação que possa entrar em pânico).

/// Valor JSON mínimo (objetos preservam a ordem do arquivo).
#[derive(Debug)]
pub(crate) enum Json {
    /// Objeto: pares `(chave, valor)` na ordem em que aparecem.
    Obj(Vec<(String, Json)>),
    /// String já com os escapes resolvidos.
    Str(String),
    /// Inteiro sem sinal, guardado como o texto dos dígitos.
    Num(String),
}

/// Profundidade máxima de objetos aninhados aceita.
pub(crate) const MAX_DEPTH: usize = 16;

/// Parser JSON recursivo descendente com limite de profundidade.
pub(crate) struct Parser<'a> {
    /// Bytes da entrada.
    s: &'a [u8],
    /// Posição atual em `s`.
    i: usize,
    /// Profundidade de objetos aninhados em curso.
    depth: usize,
}

impl<'a> Parser<'a> {
    /// Cria um parser posicionado no início de `src`.
    ///
    /// # Argumentos
    /// - `src`: texto JSON completo.
    ///
    /// # Retornos
    /// Um parser com posição 0 e profundidade 0.
    pub(crate) fn new(src: &'a str) -> Self {
        Self {
            s: src.as_bytes(),
            i: 0,
            depth: 0,
        }
    }

    /// Lê um documento inteiro: um valor seguido só de espaços em branco.
    ///
    /// # Retornos
    /// O valor raiz.
    ///
    /// # Errors
    /// - Qualquer erro de [`Parser::value`];
    /// - `"conteúdo após o JSON"` se sobrar algo além de espaços depois do valor.
    pub(crate) fn document(&mut self) -> Result<Json, String> {
        let v = self.value()?;
        self.ws();
        if self.i == self.s.len() {
            Ok(v)
        } else {
            Err("conteúdo após o JSON".into())
        }
    }

    /// Avança a posição sobre espaços em branco ASCII.
    fn ws(&mut self) {
        while self.s.get(self.i).is_some_and(u8::is_ascii_whitespace) {
            self.i += 1;
        }
    }

    /// Consome o byte `c` (depois de pular espaços).
    ///
    /// # Argumentos
    /// - `c`: byte esperado.
    ///
    /// # Errors
    /// `"esperava '<c>' na posição <i>"` se o próximo byte não for `c` ou a
    /// entrada acabar.
    fn eat(&mut self, c: u8) -> Result<(), String> {
        self.ws();
        if self.s.get(self.i) == Some(&c) {
            self.i += 1;
            Ok(())
        } else {
            Err(format!("esperava '{}' na posição {}", c as char, self.i))
        }
    }

    /// Lê uma string JSON (escapes `\" \\ / n r t`).
    ///
    /// # Retornos
    /// O conteúdo da string com os escapes resolvidos.
    ///
    /// # Errors
    /// - falta da aspa inicial (ver [`Parser::eat`]);
    /// - `"string não terminada"` / `"escape incompleto"` se a entrada acabar;
    /// - `"escape não suportado"` para qualquer outro escape (incl. `\u`);
    /// - erro de UTF-8 inválido.
    fn string(&mut self) -> Result<String, String> {
        self.eat(b'"')?;
        let mut out = Vec::new();
        loop {
            let b = *self.s.get(self.i).ok_or("string não terminada")?;
            self.i += 1;
            match b {
                b'"' => break,
                b'\\' => {
                    let e = *self.s.get(self.i).ok_or("escape incompleto")?;
                    self.i += 1;
                    out.push(match e {
                        b'"' => b'"',
                        b'\\' => b'\\',
                        b'/' => b'/',
                        b'n' => b'\n',
                        b'r' => b'\r',
                        b't' => b'\t',
                        _ => return Err("escape não suportado".into()),
                    });
                }
                _ => out.push(b),
            }
        }
        String::from_utf8(out).map_err(|e| e.to_string())
    }

    /// Lê um valor: objeto, string ou inteiro sem sinal.
    ///
    /// # Retornos
    /// O valor lido.
    ///
    /// # Errors
    /// - `"JSON aninhado demais"` além de [`MAX_DEPTH`] objetos aninhados;
    /// - `"valor JSON não suportado na posição <i>"` para qualquer outro tipo;
    /// - erros de [`Parser::string`] e [`Parser::object`].
    fn value(&mut self) -> Result<Json, String> {
        self.ws();
        match self.s.get(self.i) {
            Some(b'{') => {
                if self.depth >= MAX_DEPTH {
                    return Err("JSON aninhado demais".into());
                }
                self.depth += 1;
                let r = self.object();
                self.depth -= 1;
                r
            }
            Some(b'"') => Ok(Json::Str(self.string()?)),
            Some(c) if c.is_ascii_digit() => {
                let st = self.i;
                while self.s.get(self.i).is_some_and(u8::is_ascii_digit) {
                    self.i += 1;
                }
                let digits = self.s.get(st..self.i).unwrap_or_default();
                Ok(Json::Num(String::from_utf8_lossy(digits).into_owned()))
            }
            _ => Err(format!("valor JSON não suportado na posição {}", self.i)),
        }
    }

    /// Lê os membros de um objeto; a posição atual está no `{`.
    ///
    /// # Retornos
    /// [`Json::Obj`] com os membros na ordem do arquivo.
    ///
    /// # Errors
    /// `"JSON inválido na posição <i>"` se faltar `,`/`}` entre membros, além
    /// dos erros de [`Parser::string`], [`Parser::eat`] e [`Parser::value`].
    fn object(&mut self) -> Result<Json, String> {
        self.i += 1;
        let mut items = Vec::new();
        self.ws();
        if self.s.get(self.i) == Some(&b'}') {
            self.i += 1;
            return Ok(Json::Obj(items));
        }
        loop {
            self.ws();
            let k = self.string()?;
            self.eat(b':')?;
            items.push((k, self.value()?));
            self.ws();
            match self.s.get(self.i) {
                Some(b',') => self.i += 1,
                Some(b'}') => {
                    self.i += 1;
                    return Ok(Json::Obj(items));
                }
                _ => return Err(format!("JSON inválido na posição {}", self.i)),
            }
        }
    }
}

/// Busca o valor da chave `k` em um objeto JSON (primeira ocorrência).
///
/// # Argumentos
/// - `o`: membros do objeto;
/// - `k`: chave procurada.
///
/// # Retornos
/// `Some(valor)` se a chave existir; senão `None`.
pub(crate) fn get<'a>(o: &'a [(String, Json)], k: &str) -> Option<&'a Json> {
    o.iter().find(|(n, _)| n == k).map(|(_, v)| v)
}

/// Extrai a string de um valor JSON opcional.
///
/// # Retornos
/// `Some(texto)` se `j` for [`Json::Str`]; senão `None`.
pub(crate) fn text(j: Option<&Json>) -> Option<&str> {
    match j {
        Some(Json::Str(s)) => Some(s),
        _ => None,
    }
}

#[cfg(test)]
#[allow(clippy::missing_docs_in_private_items)]
mod tests {
    //! Testes do parser JSON: escapes, limites e entradas malformadas.

    use super::*;

    /// Faz o parse de um documento completo.
    fn doc(src: &str) -> Result<Json, String> {
        Parser::new(src).document()
    }

    #[test]
    fn parses_all_supported_escapes() {
        let Json::Obj(o) = doc(r#"{"a":"\"\\\/\n\r\t"}"#).unwrap() else {
            panic!("esperava objeto");
        };
        assert_eq!(text(get(&o, "a")), Some("\"\\/\n\r\t"));
        assert_eq!(text(get(&o, "b")), None);
    }

    #[test]
    fn parses_numbers_and_empty_objects() {
        let Json::Obj(o) = doc(" { \"n\" : 42 , \"e\" : { } } ").unwrap() else {
            panic!("esperava objeto");
        };
        assert!(matches!(get(&o, "n"), Some(Json::Num(n)) if n == "42"));
        assert!(matches!(get(&o, "e"), Some(Json::Obj(v)) if v.is_empty()));
        assert_eq!(text(get(&o, "n")), None);
    }

    #[test]
    fn rejects_unsupported_and_malformed() {
        for src in [
            "",
            "[]",
            "-1",
            "true",
            "{",
            "{\"a\"}",
            "{\"a\":1",
            "{\"a\":1 x",
            "{\"a\":\"x",
            "{\"a\":\"\\q\"}",
            "{\"a\":\"\\u0041\"}",
            "{\"a\":\"\\",
            "{} x",
            "{\"a\":tru}",
            "{1:2}",
        ] {
            assert!(doc(src).is_err(), "{src}");
        }
    }

    #[test]
    fn rejects_invalid_utf8_after_escape_resolution() {
        // Bytes soltos não são possíveis num &str; um escape não gera bytes
        // inválidos, então o caminho de UTF-8 inválido só é alcançável com
        // bytes crus. Simulamos com um parser sobre bytes inválidos.
        let bytes = [b'"', 0xFF, b'"'];
        let mut p = Parser {
            s: &bytes,
            i: 0,
            depth: 0,
        };
        assert!(p.string().is_err());
    }

    #[test]
    fn depth_limit_is_enforced() {
        let n = MAX_DEPTH + 1;
        let deep = format!("{}{}", "{\"a\":".repeat(n), "1") + &"}".repeat(n);
        assert!(doc(&deep).unwrap_err().contains("aninhado"));
        let ok = format!("{}{}", "{\"a\":".repeat(MAX_DEPTH), "1") + &"}".repeat(MAX_DEPTH);
        assert!(doc(&ok).is_ok());
    }
}
