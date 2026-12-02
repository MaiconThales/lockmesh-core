//! Gerador de tokens de design do Lockmesh (`lockmesh-tokens-gen`).
//!
//! Lê `design/tokens.json` (formato DTCG) e escreve
//! `crates/vault-tokens/src/generated.rs` e
//! `design/dart/lib/lockmesh_tokens.dart`. Usa só `std`.
//!
//! Invariantes:
//! - a saída é determinística (segue a ordem do JSON);
//! - `tokens.json` é tratado como não confiável: profundidade limitada, nomes
//!   restritos a kebab-case sem palavras reservadas de Rust/Dart, valores
//!   validados e identificadores gerados únicos;
//! - com `--check` nada é escrito: o processo falha se algum arquivo gerado
//!   diferir do que seria gerado (usado no CI).
//!
//! O binário (`main.rs`) só chama [`cli`]; toda a lógica fica aqui para ser
//! testada.

mod emit_dart;
mod emit_rust;
mod json;
mod naming;
mod tokens;

use std::io::Write;
use std::path::{Path, PathBuf};

/// Cabeçalho dos arquivos gerados (marca `@generated`).
const HEADER: &str = "@generated por design/gen a partir de design/tokens.json. NÃO EDITE.";

/// Caminho de `tokens.json`, relativo à raiz do repositório.
const TOKENS_JSON: &str = "design/tokens.json";
/// Caminho da saída Rust, relativo à raiz do repositório.
const OUT_RUST: &str = "crates/vault-tokens/src/generated.rs";
/// Caminho da saída Dart, relativo à raiz do repositório.
const OUT_DART: &str = "design/dart/lib/lockmesh_tokens.dart";

/// Código de saída: sucesso (gerado, ou conferido sem diferença).
pub const EXIT_OK: u8 = 0;
/// Código de saída: falha (erro de leitura/validação/escrita, ou `--check`
/// encontrou arquivo desatualizado).
pub const EXIT_FAILURE: u8 = 1;
/// Código de saída: argumento de linha de comando inválido.
pub const EXIT_USAGE: u8 = 2;

/// Escreve `content` em `path` se o conteúdo mudou.
///
/// # Argumentos
/// - `path`: arquivo de destino (pode não existir);
/// - `content`: conteúdo desejado;
/// - `check`: se `true`, só compara e nunca escreve.
///
/// # Retornos
/// `true` se o arquivo diferia de `content` (e, sem `check`, foi reescrito).
///
/// # Errors
/// `"<caminho>: <erro de E/S>"` se a leitura falhar por motivo diferente de
/// arquivo inexistente, ou se a criação do diretório ou a escrita falharem.
fn sync(path: &Path, content: &str, check: bool) -> Result<bool, String> {
    let cur = match std::fs::read_to_string(path) {
        Ok(c) => c,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(e) => return Err(format!("{}: {e}", path.display())),
    };
    if cur == content {
        return Ok(false);
    }
    if check {
        return Ok(true);
    }
    if let Some(p) = path.parent() {
        std::fs::create_dir_all(p).map_err(|e| format!("{}: {e}", p.display()))?;
    }
    std::fs::write(path, content).map_err(|e| format!("{}: {e}", path.display()))?;
    Ok(true)
}

/// Gera (ou confere) as saídas a partir da raiz de um repositório.
///
/// # Argumentos
/// - `root`: raiz do repositório (contém `design/tokens.json`);
/// - `check`: se `true`, só confere, sem escrever.
///
/// # Retornos
/// `true` se algum arquivo gerado diferia do esperado.
///
/// # Errors
/// - `"tokens.json: ..."` se `design/tokens.json` não puder ser lido;
/// - mensagem de validação se o JSON ou os tokens forem inválidos (sintaxe,
///   profundidade, tipos, valores, nomes inválidos/reservados/repetidos,
///   chaves `$...` ou campos de tipografia repetidos, filhos ao lado de
///   `$value`);
/// - `"<caminho>: ..."` em falha de E/S ao ler ou escrever uma saída.
pub fn run_in(root: &Path, check: bool) -> Result<bool, String> {
    let src =
        std::fs::read_to_string(root.join(TOKENS_JSON)).map_err(|e| format!("tokens.json: {e}"))?;
    let tree = tokens::parse_tokens(&src)?;
    let a = sync(&root.join(OUT_RUST), &emit_rust::gen_rust(&tree), check)?;
    let b = sync(&root.join(OUT_DART), &emit_dart::gen_dart(&tree), check)?;
    Ok(a || b)
}

/// Raiz do repositório `lockmesh-core`, deduzida do local deste crate
/// (`design/gen` fica dois níveis abaixo da raiz).
///
/// # Retornos
/// O caminho da raiz (não canonizado).
#[must_use]
pub fn repo_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

/// Executa o gerador como linha de comando.
///
/// Aceita no máximo o argumento `--check`; qualquer outro é erro de uso.
/// Mensagens vão para `err`: o argumento desconhecido (ecoado com escape
/// `Debug`), caminhos e a descrição do erro de E/S ou de validação. Nenhum
/// dado sensível passa por aqui (só tokens de design públicos).
///
/// # Argumentos
/// - `args`: argumentos sem o nome do programa;
/// - `root`: raiz do repositório (ver [`repo_root`]);
/// - `err`: destino das mensagens (stderr no binário).
///
/// # Retornos
/// [`EXIT_OK`], [`EXIT_FAILURE`] (erro ou, com `--check`, saída
/// desatualizada) ou [`EXIT_USAGE`] (argumento inválido).
pub fn cli<I, W>(args: I, root: &Path, err: &mut W) -> u8
where
    I: IntoIterator<Item = String>,
    W: Write + ?Sized,
{
    let mut check = false;
    for a in args {
        if a == "--check" {
            check = true;
        } else {
            let _ = writeln!(
                err,
                "argumento desconhecido: {a:?}\nuso: lockmesh-tokens-gen [--check]"
            );
            return EXIT_USAGE;
        }
    }
    match run_in(root, check) {
        Ok(true) if check => {
            let _ = writeln!(
                err,
                "tokens desatualizados: rode `cargo run -p lockmesh-tokens-gen`"
            );
            EXIT_FAILURE
        }
        Ok(_) => EXIT_OK,
        Err(e) => {
            let _ = writeln!(err, "erro: {e}");
            EXIT_FAILURE
        }
    }
}

#[cfg(test)]
#[allow(clippy::missing_docs_in_private_items)]
mod tests {
    //! Testes de ponta a ponta: E/S, modo `--check`, CLI e os tokens reais.

    use super::*;
    use crate::json::{Json, Parser, get, text};

    /// Fonte de tokens pequena que exercita cor, dimensão e tipografia.
    const OK: &str = r##"{"$description":"raiz","c":{"$description":"Cores","x":{"$type":"color","$value":"#0A0B0C","$description":"a\nb\r\t c."},"y":{"$type":"dimension","$value":"8px"}},"t":{"s":{"$type":"typography","$value":{"fontFamily":"It's $x \\ y","fontWeight":700,"fontSize":"24px"}}}}"##;

    /// Contador para nomes de diretório temporário únicos dentro do processo.
    static TMP_SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

    /// Cria um diretório temporário novo e vazio (com `design/`) para o teste.
    ///
    /// O nome combina pid, contador do processo e o relógio (ns), e a criação
    /// é exclusiva (`create_dir`, que falha se o caminho já existir, inclusive
    /// como symlink): nunca reaproveita nem apaga um caminho preexistente.
    ///
    /// # Panics
    /// Se o caminho já existir ou não conseguir criar o diretório.
    fn tmp(tag: &str) -> PathBuf {
        let seq = TMP_SEQ.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let nanos = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_nanos());
        let d =
            std::env::temp_dir().join(format!("lmtg-{}-{seq}-{nanos}-{tag}", std::process::id()));
        std::fs::create_dir(&d).unwrap_or_else(|e| panic!("{}: {e}", d.display()));
        std::fs::create_dir(d.join("design")).unwrap();
        d
    }

    #[test]
    fn tmp_creates_distinct_fresh_dirs() {
        let a = tmp("u");
        let b = tmp("u");
        assert_ne!(a, b);
        assert!(a.join("design").is_dir() && b.join("design").is_dir());
        let _ = std::fs::remove_dir_all(&a);
        let _ = std::fs::remove_dir_all(&b);
    }

    /// Lê os `tokens.json` reais do repositório.
    ///
    /// # Panics
    /// Se o arquivo não puder ser lido.
    fn real_tokens() -> String {
        std::fs::read_to_string(repo_root().join(TOKENS_JSON)).unwrap()
    }

    /// Roda [`cli`] e devolve o código e o texto de stderr.
    fn run_cli(args: &[&str], root: &Path) -> (u8, String) {
        let mut err = Vec::new();
        let code = cli(args.iter().map(|s| (*s).to_string()), root, &mut err);
        (code, String::from_utf8(err).unwrap())
    }

    #[test]
    fn run_in_generates_then_is_idempotent_and_check_detects_diff() {
        let d = tmp("run");
        std::fs::write(d.join(TOKENS_JSON), OK).unwrap();
        assert!(run_in(&d, true).unwrap());
        assert!(!d.join(OUT_RUST).exists());
        assert!(run_in(&d, false).unwrap());
        assert!(!run_in(&d, false).unwrap());
        assert!(!run_in(&d, true).unwrap());
        std::fs::write(d.join(OUT_DART), "x").unwrap();
        assert!(run_in(&d, true).unwrap());
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn run_in_reports_missing_tokens_and_read_errors() {
        let d = tmp("err");
        assert!(run_in(&d, false).unwrap_err().contains("tokens.json"));
        std::fs::write(d.join(TOKENS_JSON), "{\"A\":{}}").unwrap();
        assert!(run_in(&d, false).unwrap_err().contains("inválido"));
        std::fs::write(d.join(TOKENS_JSON), OK).unwrap();
        // Um diretório no lugar do arquivo gerado: a leitura falha com erro
        // que não é NotFound.
        std::fs::create_dir_all(d.join(OUT_RUST)).unwrap();
        let e = run_in(&d, false).unwrap_err();
        assert!(e.contains("generated.rs"), "{e}");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn sync_reports_read_error_when_parent_is_a_file() {
        let d = tmp("w");
        let blocker = d.join("f");
        std::fs::write(&blocker, "x").unwrap();
        // O pai é um arquivo: a leitura falha (não é NotFound em todo SO) ou,
        // se for NotFound, `create_dir_all` falha. Em ambos os casos é erro.
        let e = sync(&blocker.join("sub/out.rs"), "c", false).unwrap_err();
        assert!(e.contains('f'), "{e}");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[cfg(unix)]
    #[test]
    fn sync_reports_mkdir_error() {
        let d = tmp("mk");
        // O pai é um link simbólico pendente: a leitura dá NotFound, e
        // `create_dir_all` falha porque o link existe mas não é diretório.
        let link = d.join("pai");
        std::os::unix::fs::symlink(d.join("nada"), &link).unwrap();
        let e = sync(&link.join("out.rs"), "c", false).unwrap_err();
        assert!(e.starts_with(&link.display().to_string()), "{e}");
        assert!(!e.contains("out.rs"), "deveria falhar no mkdir: {e}");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[cfg(unix)]
    #[test]
    fn sync_reports_write_error() {
        let d = tmp("wr");
        // Link simbólico pendente: a leitura dá NotFound (trata como vazio), o
        // pai existe, mas a escrita falha porque o diretório do alvo não existe.
        let link = d.join("out.rs");
        std::os::unix::fs::symlink(d.join("nao-existe/alvo.rs"), &link).unwrap();
        let e = sync(&link, "c", false).unwrap_err();
        assert!(e.contains("out.rs"), "{e}");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn cli_success_stale_error_and_usage() {
        let d = tmp("cli");
        std::fs::write(d.join(TOKENS_JSON), OK).unwrap();
        let (code, msg) = run_cli(&["--check"], &d);
        assert_eq!(code, EXIT_FAILURE);
        assert!(msg.contains("desatualizados"), "{msg}");
        assert_eq!(run_cli(&[], &d), (EXIT_OK, String::new()));
        assert_eq!(run_cli(&["--check"], &d), (EXIT_OK, String::new()));
        let (code, msg) = run_cli(&["--chek"], &d);
        assert_eq!(code, EXIT_USAGE);
        assert!(msg.contains("--chek") && msg.contains("uso:"), "{msg}");
        std::fs::remove_file(d.join(TOKENS_JSON)).unwrap();
        let (code, msg) = run_cli(&[], &d);
        assert_eq!(code, EXIT_FAILURE);
        assert!(msg.starts_with("erro: tokens.json"), "{msg}");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn repo_outputs_are_up_to_date() {
        // Só `--check`: nunca escreve no repositório.
        assert_eq!(
            run_cli(&["--check"], &repo_root()),
            (EXIT_OK, String::new())
        );
    }

    #[test]
    fn real_tokens_parse_are_stable_and_safe_for_flutter() {
        let src = real_tokens();
        let t = tokens::parse_tokens(&src).unwrap();
        let r = emit_rust::gen_rust(&t);
        assert_eq!(r, emit_rust::gen_rust(&tokens::parse_tokens(&src).unwrap()));
        assert!(r.contains("pub const TOUCH_MIN: f32 = 44.0;"));
        let d = emit_dart::gen_dart(&t);
        for c in ["Radius", "Size", "Icon", "Space"] {
            assert!(d.contains(&format!("abstract final class Lm{c} {{")), "{c}");
            assert!(!d.contains(&format!(" class {c} {{")));
        }
    }

    #[test]
    fn root_description_documents_typography_derivations() {
        let Json::Obj(o) = Parser::new(&real_tokens()).document().unwrap() else {
            panic!("raiz deve ser objeto");
        };
        let desc = text(get(&o, "$description")).unwrap();
        for s in ["body-large", "14/15", "password-highlight", "15-20"] {
            assert!(desc.contains(s), "falta {s:?} no $description raiz");
        }
    }

    #[test]
    fn descriptions_stay_on_one_line() {
        let t = tokens::parse_tokens(OK).unwrap();
        for out in [emit_rust::gen_rust(&t), emit_dart::gen_dart(&t)] {
            assert!(out.contains("/// a b c."), "{out}");
            for l in out.lines() {
                let l = l.trim_start();
                assert!(!l.starts_with("b ") && !l.starts_with('\t'));
            }
        }
    }
}
