//! Binário `lockmesh-tokens-gen`: só repassa os argumentos para
//! [`lockmesh_tokens_gen::cli`] e converte o resultado em [`ExitCode`].
//!
//! Uso: `cargo run -p lockmesh-tokens-gen [-- --check]`.

use std::process::ExitCode;

/// Ponto de entrada: delega toda a lógica à biblioteca.
fn main() -> ExitCode {
    let root = lockmesh_tokens_gen::repo_root();
    ExitCode::from(lockmesh_tokens_gen::cli(
        std::env::args().skip(1),
        &root,
        &mut std::io::stderr(),
    ))
}
