//! `vault-tokens`: Tokens de design do Lockmesh gerados para Rust.
//!
//! Os valores vêm de `design/tokens.json` via `design/gen`
//! (`cargo run -p lockmesh-tokens-gen`); não edite `generated.rs` à mão. O CI
//! roda o gerador com `--check` para garantir que o arquivo está em dia.
//!
//! Convenções: cores são `u32` `0xRRGGBB` (sem alfa), dimensões são `f32` em
//! px, pesos de fonte são `u16` (1..=1000) e famílias de fonte são `&str`.
//! Todos os itens também ficam acessíveis na raiz do crate.

/// Constantes geradas a partir de `design/tokens.json` (um módulo por grupo,
/// uma constante por token).
pub mod generated;

pub use generated::*;

#[cfg(test)]
#[allow(clippy::missing_docs_in_private_items)]
mod tests {
    //! Testes de acessibilidade dos tokens: contraste WCAG AA dos pares de
    //! texto/fundo nos dois temas e alvo de toque mínimo.

    use super::generated::{color, size, typography};

    /// Luminância relativa (WCAG 2.x) de uma cor `0xRRGGBB`.
    ///
    /// # Retornos
    /// Valor em `0.0..=1.0`.
    fn lum(c: u32) -> f64 {
        let ch = |s: u32| {
            let v = f64::from((c >> s) & 0xFF) / 255.0;
            if v <= 0.03928 {
                v / 12.92
            } else {
                ((v + 0.055) / 1.055).powf(2.4)
            }
        };
        0.2126 * ch(16) + 0.7152 * ch(8) + 0.0722 * ch(0)
    }

    /// Razão de contraste WCAG entre duas cores `0xRRGGBB`.
    ///
    /// # Retornos
    /// Valor em `1.0..=21.0`, independente da ordem dos argumentos.
    fn ratio(a: u32, b: u32) -> f64 {
        let (x, y) = (lum(a), lum(b));
        (x.max(y) + 0.05) / (x.min(y) + 0.05)
    }

    #[test]
    fn contrast_helpers_match_known_values() {
        assert!((ratio(0x000000, 0xFFFFFF) - 21.0).abs() < 1e-9);
        assert!((ratio(0xFFFFFF, 0x000000) - 21.0).abs() < 1e-9);
        assert!((ratio(0x777777, 0x777777) - 1.0).abs() < 1e-9);
    }

    #[test]
    fn text_pairs_meet_wcag_aa() {
        let pairs = [
            (color::light::TEXT, color::light::BACKGROUND),
            (color::light::TEXT, color::light::SURFACE),
            (color::light::TEXT_SECONDARY, color::light::SURFACE),
            (color::light::ACCENT, color::light::SURFACE),
            (color::light::ACCENT, color::light::ACCENT_SOFT),
            (color::light::WARNING, color::light::WARNING_SOFT),
            (color::light::SUCCESS, color::light::SURFACE),
            (color::dark::TEXT, color::dark::BACKGROUND),
            (color::dark::TEXT, color::dark::SURFACE),
            (color::dark::TEXT_SECONDARY, color::dark::SURFACE),
            (color::dark::ACCENT, color::dark::SURFACE),
            (color::dark::ACCENT, color::dark::ACCENT_SOFT),
            (color::dark::WARNING, color::dark::WARNING_SOFT),
            (color::dark::SUCCESS, color::dark::SURFACE),
        ];
        for (fg, bg) in pairs {
            let r = ratio(fg, bg);
            assert!(r >= 4.5, "{fg:06X} sobre {bg:06X}: {r:.2}");
        }
    }

    #[test]
    fn touch_target_at_least_44() {
        let min = std::hint::black_box(size::TOUCH_MIN);
        assert!(min >= 44.0);
    }

    #[test]
    fn font_weights_in_css_range() {
        let weights = std::hint::black_box([
            typography::title::FONT_WEIGHT,
            typography::body::FONT_WEIGHT,
            typography::body_large::FONT_WEIGHT,
            typography::label::FONT_WEIGHT,
            typography::password::FONT_WEIGHT,
            typography::password_highlight::FONT_WEIGHT,
        ]);
        for w in weights {
            assert!((1..=1000).contains(&w), "{w}");
        }
    }

    #[test]
    fn reexports_reach_generated_items() {
        assert!((crate::radius::CARD - super::generated::radius::CARD).abs() < f32::EPSILON);
    }
}
