import SwiftUI

/// Espaciados base (múltiplos de 4 pt).
public enum QSymSpacing {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 16
    public static let l: CGFloat = 24
    public static let xl: CGFloat = 40
}

/// Tipografía basada en estilos dinámicos del sistema (respeta Dynamic Type).
public enum QSymTypography {
    public static let display = Font.system(.largeTitle, design: .rounded).weight(.bold)
    public static let title = Font.system(.title3, design: .rounded).weight(.semibold)
    public static let body = Font.body
    public static let caption = Font.footnote
}
