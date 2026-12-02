// @generated por design/gen a partir de design/tokens.json. NÃO EDITE.
//
// Cores são ARGB (`0xFFRRGGBB`, compatível com `Color(int)`); dimensões em px.

library;

/// Tema claro.
abstract final class LmColorLight {
  /// Fundo da tela.
  static const int background = 0xFFF4F6F9;
  /// Superfície de cartões e painéis.
  static const int surface = 0xFFFFFFFF;
  /// Bordas e divisores.
  static const int border = 0xFFDFE3EA;
  /// Texto principal.
  static const int text = 0xFF151922;
  /// Texto secundário.
  static const int textSecondary = 0xFF596273;
  /// Destaque.
  static const int accent = 0xFF2453D4;
  /// Destaque suave (fundos).
  static const int accentSoft = 0xFFE6ECFB;
  /// Sucesso / sync.
  static const int success = 0xFF1B7442;
  /// Aviso / conflito.
  static const int warning = 0xFFA14805;
  /// Aviso suave (fundos).
  static const int warningSoft = 0xFFFCEEDF;
}

/// Tema escuro.
abstract final class LmColorDark {
  /// Fundo da tela.
  static const int background = 0xFF0E1014;
  /// Superfície de cartões e painéis.
  static const int surface = 0xFF171A20;
  /// Bordas e divisores.
  static const int border = 0xFF2A2F39;
  /// Texto principal.
  static const int text = 0xFFE9EBEF;
  /// Texto secundário.
  static const int textSecondary = 0xFFA0A8B6;
  /// Destaque.
  static const int accent = 0xFF7C9BFF;
  /// Destaque suave (fundos).
  static const int accentSoft = 0xFF1F2A4A;
  /// Sucesso / sync.
  static const int success = 0xFF5BD08C;
  /// Aviso / conflito.
  static const int warning = 0xFFF3A64A;
  /// Aviso suave (fundos).
  static const int warningSoft = 0xFF36260F;
}

/// Título.
abstract final class LmTypographyTitle {
  /// Token `font-family`.
  static const String fontFamily = 'Inter';
  /// Token `font-weight`.
  static const int fontWeight = 700;
  /// Token `font-size`.
  static const double fontSize = 24.0;
}

/// Corpo (14).
abstract final class LmTypographyBody {
  /// Token `font-family`.
  static const String fontFamily = 'Inter';
  /// Token `font-weight`.
  static const int fontWeight = 400;
  /// Token `font-size`.
  static const double fontSize = 14.0;
}

/// Corpo (15).
abstract final class LmTypographyBodyLarge {
  /// Token `font-family`.
  static const String fontFamily = 'Inter';
  /// Token `font-weight`.
  static const int fontWeight = 400;
  /// Token `font-size`.
  static const double fontSize = 15.0;
}

/// Rótulo.
abstract final class LmTypographyLabel {
  /// Token `font-family`.
  static const String fontFamily = 'Inter';
  /// Token `font-weight`.
  static const int fontWeight = 400;
  /// Token `font-size`.
  static const double fontSize = 12.0;
}

/// Senha (15).
abstract final class LmTypographyPassword {
  /// Token `font-family`.
  static const String fontFamily = 'JetBrains Mono';
  /// Token `font-weight`.
  static const int fontWeight = 500;
  /// Token `font-size`.
  static const double fontSize = 15.0;
}

/// Senha em destaque (20).
abstract final class LmTypographyPasswordHighlight {
  /// Token `font-family`.
  static const String fontFamily = 'JetBrains Mono';
  /// Token `font-weight`.
  static const int fontWeight = 500;
  /// Token `font-size`.
  static const double fontSize = 20.0;
}

/// Raios de borda. DERIVAÇÃO: as faixas 10-12 e 14-16 da prancha viraram dois tokens cada.
abstract final class LmRadius {
  /// Chips internos.
  static const double chip = 8.0;
  /// Botões e campos (limite inferior da faixa 10-12) [derivado da faixa].
  static const double controlSm = 10.0;
  /// Botões e campos (limite superior da faixa 10-12) [derivado da faixa].
  static const double control = 12.0;
  /// Cartões (limite inferior da faixa 14-16) [derivado da faixa].
  static const double cardSm = 14.0;
  /// Cartões (limite superior da faixa 14-16) [derivado da faixa].
  static const double card = 16.0;
  /// Painéis.
  static const double panel = 18.0;
}

/// Espaçamento: regra de múltiplos de 4. Só `unit` vem da prancha; s4..s32 são derivados.
abstract final class LmSpace {
  /// Único valor de espaçamento da prancha: unidade base, sempre em múltiplos de 4.
  static const double unit = 4.0;
  /// derivado da regra de múltiplos de 4.
  static const double s4 = 4.0;
  /// derivado da regra de múltiplos de 4.
  static const double s8 = 8.0;
  /// derivado da regra de múltiplos de 4.
  static const double s12 = 12.0;
  /// derivado da regra de múltiplos de 4.
  static const double s16 = 16.0;
  /// derivado da regra de múltiplos de 4.
  static const double s24 = 24.0;
  /// derivado da regra de múltiplos de 4.
  static const double s32 = 32.0;
}

/// Dimensões de interação.
abstract final class LmSize {
  /// Alvo de toque mínimo.
  static const double touchMin = 44.0;
}

/// Ícones: traço de 2 px, 16 a 22 px.
abstract final class LmIcon {
  /// Espessura do traço.
  static const double stroke = 2.0;
  /// Tamanho mínimo.
  static const double sizeMin = 16.0;
  /// Tamanho máximo.
  static const double sizeMax = 22.0;
}
