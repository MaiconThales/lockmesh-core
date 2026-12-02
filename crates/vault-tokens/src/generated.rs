//! @generated por design/gen a partir de design/tokens.json. NÃO EDITE.
//!
//! Cores são `0xRRGGBB`; dimensões em px (`f32`).

/// Paleta por tema.
pub mod color {
    /// Tema claro.
    pub mod light {
        /// Fundo da tela.
        pub const BACKGROUND: u32 = 0xF4F6F9;
        /// Superfície de cartões e painéis.
        pub const SURFACE: u32 = 0xFFFFFF;
        /// Bordas e divisores.
        pub const BORDER: u32 = 0xDFE3EA;
        /// Texto principal.
        pub const TEXT: u32 = 0x151922;
        /// Texto secundário.
        pub const TEXT_SECONDARY: u32 = 0x596273;
        /// Destaque.
        pub const ACCENT: u32 = 0x2453D4;
        /// Destaque suave (fundos).
        pub const ACCENT_SOFT: u32 = 0xE6ECFB;
        /// Sucesso / sync.
        pub const SUCCESS: u32 = 0x1B7442;
        /// Aviso / conflito.
        pub const WARNING: u32 = 0xA14805;
        /// Aviso suave (fundos).
        pub const WARNING_SOFT: u32 = 0xFCEEDF;
    }
    /// Tema escuro.
    pub mod dark {
        /// Fundo da tela.
        pub const BACKGROUND: u32 = 0x0E1014;
        /// Superfície de cartões e painéis.
        pub const SURFACE: u32 = 0x171A20;
        /// Bordas e divisores.
        pub const BORDER: u32 = 0x2A2F39;
        /// Texto principal.
        pub const TEXT: u32 = 0xE9EBEF;
        /// Texto secundário.
        pub const TEXT_SECONDARY: u32 = 0xA0A8B6;
        /// Destaque.
        pub const ACCENT: u32 = 0x7C9BFF;
        /// Destaque suave (fundos).
        pub const ACCENT_SOFT: u32 = 0x1F2A4A;
        /// Sucesso / sync.
        pub const SUCCESS: u32 = 0x5BD08C;
        /// Aviso / conflito.
        pub const WARNING: u32 = 0xF3A64A;
        /// Aviso suave (fundos).
        pub const WARNING_SOFT: u32 = 0x36260F;
    }
}

/// Estilos de texto.
pub mod typography {
    /// Título.
    pub mod title {
        /// Token `font-family`.
        pub const FONT_FAMILY: &str = "Inter";
        /// Token `font-weight`.
        pub const FONT_WEIGHT: u16 = 700;
        /// Token `font-size`.
        pub const FONT_SIZE: f32 = 24.0;
    }
    /// Corpo (14).
    pub mod body {
        /// Token `font-family`.
        pub const FONT_FAMILY: &str = "Inter";
        /// Token `font-weight`.
        pub const FONT_WEIGHT: u16 = 400;
        /// Token `font-size`.
        pub const FONT_SIZE: f32 = 14.0;
    }
    /// Corpo (15).
    pub mod body_large {
        /// Token `font-family`.
        pub const FONT_FAMILY: &str = "Inter";
        /// Token `font-weight`.
        pub const FONT_WEIGHT: u16 = 400;
        /// Token `font-size`.
        pub const FONT_SIZE: f32 = 15.0;
    }
    /// Rótulo.
    pub mod label {
        /// Token `font-family`.
        pub const FONT_FAMILY: &str = "Inter";
        /// Token `font-weight`.
        pub const FONT_WEIGHT: u16 = 400;
        /// Token `font-size`.
        pub const FONT_SIZE: f32 = 12.0;
    }
    /// Senha (15).
    pub mod password {
        /// Token `font-family`.
        pub const FONT_FAMILY: &str = "JetBrains Mono";
        /// Token `font-weight`.
        pub const FONT_WEIGHT: u16 = 500;
        /// Token `font-size`.
        pub const FONT_SIZE: f32 = 15.0;
    }
    /// Senha em destaque (20).
    pub mod password_highlight {
        /// Token `font-family`.
        pub const FONT_FAMILY: &str = "JetBrains Mono";
        /// Token `font-weight`.
        pub const FONT_WEIGHT: u16 = 500;
        /// Token `font-size`.
        pub const FONT_SIZE: f32 = 20.0;
    }
}

/// Raios de borda. DERIVAÇÃO: as faixas 10-12 e 14-16 da prancha viraram dois tokens cada.
pub mod radius {
    /// Chips internos.
    pub const CHIP: f32 = 8.0;
    /// Botões e campos (limite inferior da faixa 10-12) [derivado da faixa].
    pub const CONTROL_SM: f32 = 10.0;
    /// Botões e campos (limite superior da faixa 10-12) [derivado da faixa].
    pub const CONTROL: f32 = 12.0;
    /// Cartões (limite inferior da faixa 14-16) [derivado da faixa].
    pub const CARD_SM: f32 = 14.0;
    /// Cartões (limite superior da faixa 14-16) [derivado da faixa].
    pub const CARD: f32 = 16.0;
    /// Painéis.
    pub const PANEL: f32 = 18.0;
}

/// Espaçamento: regra de múltiplos de 4. Só `unit` vem da prancha; s4..s32 são derivados.
pub mod space {
    /// Único valor de espaçamento da prancha: unidade base, sempre em múltiplos de 4.
    pub const UNIT: f32 = 4.0;
    /// derivado da regra de múltiplos de 4.
    pub const S4: f32 = 4.0;
    /// derivado da regra de múltiplos de 4.
    pub const S8: f32 = 8.0;
    /// derivado da regra de múltiplos de 4.
    pub const S12: f32 = 12.0;
    /// derivado da regra de múltiplos de 4.
    pub const S16: f32 = 16.0;
    /// derivado da regra de múltiplos de 4.
    pub const S24: f32 = 24.0;
    /// derivado da regra de múltiplos de 4.
    pub const S32: f32 = 32.0;
}

/// Dimensões de interação.
pub mod size {
    /// Alvo de toque mínimo.
    pub const TOUCH_MIN: f32 = 44.0;
}

/// Ícones: traço de 2 px, 16 a 22 px.
pub mod icon {
    /// Espessura do traço.
    pub const STROKE: f32 = 2.0;
    /// Tamanho mínimo.
    pub const SIZE_MIN: f32 = 16.0;
    /// Tamanho máximo.
    pub const SIZE_MAX: f32 = 22.0;
}
