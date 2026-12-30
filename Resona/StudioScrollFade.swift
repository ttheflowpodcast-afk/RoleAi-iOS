import SwiftUI

extension View {
    /// System navigation bars and sheets already know the visible content
    /// rectangle. Never subtract the keyboard or safe area from it again.
    func studioScrollFade() -> some View {
        scrollEdgeEffectStyle(.soft,for:.vertical)
    }

    /// Keep the control layer sharp. The material tapers behind the controls
    /// instead of fading the list, its first row, or a text insertion point.
    func studioBar(_ edge:VerticalEdge,grouped:Bool = false) -> some View {
        frame(maxWidth:.infinity)
            .background {
                StudioEdgeBackdrop(edge:edge,grouped:grouped)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }

    func drawerEdges() -> some View { modifier(DrawerEdges()) }
}

private struct StudioEdgeBackdrop:View {
    let edge:VerticalEdge
    let grouped:Bool
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body:some View {
        let base = Color(uiColor:grouped ? .systemGroupedBackground : .systemBackground)
        let top = edge == .top
        let outside:Edge.Set = top ? .top : .bottom
        let inside:Edge.Set = top ? .bottom : .top
        if solid {
            base.ignoresSafeArea(.container,edges:outside)
        } else {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(base.opacity(0.66))
                .mask {
                    LinearGradient(stops:[
                        .init(color:.black,location:0),
                        .init(color:.black.opacity(0.99),location:0.32),
                        .init(color:.black.opacity(0.85),location:0.58),
                        .init(color:.black.opacity(0.36),location:0.80),
                        .init(color:.black.opacity(0.06),location:0.94),
                        .init(color:.clear,location:1)
                    ],startPoint:top ? .top : .bottom,endPoint:top ? .bottom : .top)
                }
                .padding(inside,-16)
                .ignoresSafeArea(.container,edges:outside)
        }
    }
}

/// The drawer floats over a translucent, moving background. Fade only the
/// scrollable links behind its action row, never the drawer surface itself.
private struct DrawerEdges:ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var fade = ScrollFade()

    func body(content:Content) -> some View {
        content
            .onScrollGeometryChange(for:ScrollFade.self) { geometry in
                ScrollFade(offset:geometry.contentOffset.y,content:geometry.contentSize.height,
                           viewport:geometry.containerSize.height,upper:geometry.contentInsets.top,
                           lower:geometry.contentInsets.bottom)
            } action: { _,value in fade = value }
            .mask {
                if solid {
                    Color.black
                } else {
                    VStack(spacing:0) {
                        LinearGradient(colors:[.black.opacity(1-Double(fade.top)),.black],
                                       startPoint:.top,endPoint:.bottom).frame(height:14)
                        Color.black
                        LinearGradient(colors:[.black,.black.opacity(1-Double(fade.bottom))],
                                       startPoint:.top,endPoint:.bottom).frame(height:28)
                        Color.black.opacity(1-Double(fade.bottom)).frame(height:50)
                    }
                }
            }
    }
}
