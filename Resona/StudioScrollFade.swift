import SwiftUI

extension View {
    /// Apply directly to the scrolling surface, inside its navigation chrome.
    func studioScrollFade(reservingBottom:CGFloat = 0) -> some View {
        modifier(StudioScrollFade(reserved:reservingBottom))
    }
}

private struct StudioScrollFade:ViewModifier {
    let reserved:CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var fade = ScrollFade()

    func body(content:Content) -> some View {
        content
            .onScrollGeometryChange(for:ScrollFade.self) { geometry in
                ScrollFade(offset:geometry.contentOffset.y,content:geometry.contentSize.height,
                           viewport:geometry.containerSize.height,upper:geometry.contentInsets.top,
                           lower:geometry.contentInsets.bottom)
            } action: { _,value in
                fade = value
            }
            .mask {
                if solid || (fade.top == 0 && fade.bottom == 0) {
                    Color.black
                } else {
                    GeometryReader { proxy in
                        let height = proxy.size.height
                        let top = min(height*0.35,fade.topInset)
                        let bottom = min(height*0.35,max(reserved,fade.bottomInset))
                        let depth = min(44,max(0,height-top-bottom)*0.20)
                        VStack(spacing:0) {
                            edge(fade.top,inset:top,depth:depth,upper:true)
                            Color.black
                            edge(fade.bottom,inset:bottom,depth:depth,upper:false)
                        }
                    }
                }
            }
    }

    private func edge(_ strength:CGFloat,inset:CGFloat,depth:CGFloat,upper:Bool) -> some View {
        let outside = Color.black.opacity(1-Double(strength))
        return VStack(spacing:0) {
            if upper { outside.frame(height:inset) }
            LinearGradient(colors:[outside,.black.opacity(1-0.48*Double(strength)),.black],
                           startPoint:upper ? .top : .bottom,endPoint:upper ? .bottom : .top)
                .frame(height:depth)
            if !upper { outside.frame(height:inset) }
        }
    }
}
