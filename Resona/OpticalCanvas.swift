import SwiftUI
import UIKit

@MainActor private enum Specimens {
    // Slice the texture once, outside the animation loop.
    static let sprites: [Image] = {
        guard let sheet = UIImage(named:"Specimens")?.cgImage else { return [] }
        let cuts = [0,314,627,942,1254]
        return (0..<16).compactMap { n in
            let i = n%4, j = n/4
            let rect = CGRect(x:cuts[i], y:cuts[j], width:cuts[i+1]-cuts[i], height:cuts[j+1]-cuts[j])
            guard let piece = sheet.cropping(to:rect) else { return nil }
            return Image(decorative:piece,scale:1)
        }
    }()
}

struct OpticalCanvas: View {
    let scene: Optics
    let touch: CGPoint?

    var body: some View {
        let sprites = Specimens.sprites
        Canvas(opaque:true) { context, size in
            let w = size.width, h = size.height
            let t = scene.time
            let center = touch ?? CGPoint(x:scene.focus.x*w,y:scene.focus.y*h)
            let radius = w*(touch == nil ? scene.diameter/2 : 0.166)
            let objects = scene.particles()
            let texture = context.resolve(Image("Jade"))
            let surface = CGRect(x:-w*0.24 + w*0.088*sin(t*1.72),y:h*scene.crest,
                                 width:w*1.48,height:w*0.88)
            let canvas = Path(CGRect(origin:.zero,size:size))
            let paper = Color(red:0.965,green:0.975,blue:0.969)
            context.fill(canvas,with:.color(paper))
            // One world in two projections. The second is clipped to the lens
            // and magnified around its physical center, even during a drag.
            func project(_ c: inout GraphicsContext) {
                c.fill(canvas,with:.color(paper))
                c.draw(texture,in:surface)
                var light = c
                light.blendMode = .screen
                let glint = CGPoint(x:w*(0.5+0.53*sin(t*1.7)),y:surface.minY+0.091*w)
                light.fill(canvas,with:.radialGradient(Gradient(colors:[
                    .white.opacity(0.72),.mint.opacity(0.18),.clear
                ]),center:glint,startRadius:0,endRadius:w*0.37))
                for item in objects where item.index < sprites.count {
                    let visibility = min(1, max(0, (item.y - 0.107) / 0.071))
                    guard visibility > 0 else { continue }
                    var tile = c
                    tile.opacity *= visibility
                    tile.translateBy(x:item.x*w,y:item.y*h)
                    tile.rotate(by:.radians(item.angle))
                    let d = item.size*w
                    tile.draw(sprites[item.index],in:CGRect(x:-d/2,y:-d/2,width:d,height:d))
                }
            }
            project(&context)
            if scene.edge > 0 {
                for x in [CGFloat.zero,w] {
                    let a = CGPoint(x:x,y:0)
                    let b = CGPoint(x:x == 0 ? 0.077*w : 0.923*w,y:0)
                    let edge = x == 0 ? Color.mint : Color(red:0.57,green:0.85,blue:0.47)
                    context.fill(canvas,with:.linearGradient(Gradient(colors:[
                        edge.opacity(0.45*scene.edge),.clear
                    ]),startPoint:a,endPoint:b))
                }
            }
            let bounds = CGRect(x:center.x-radius,y:center.y-radius,width:2*radius,height:2*radius)
            let circle = Path(ellipseIn:bounds)
            var lens = context
            lens.opacity = scene.glass
            var shadow = lens
            shadow.addFilter(.shadow(color:.black.opacity(0.32),radius:5,y:3))
            shadow.fill(circle,with:.color(paper))
            var inside = lens
            inside.clip(to:circle)
            inside.translateBy(x:center.x,y:center.y)
            let zoom = touch == nil ? 1.61 : 2.04
            inside.scaleBy(x:zoom,y:zoom)
            inside.translateBy(x:-center.x,y:-center.y)
            project(&inside)
            lens.fill(circle,with:.radialGradient(Gradient(stops:[
                .init(color:.clear,location:0.79),.init(color:.white.opacity(0.13),location:0.94),
                .init(color:.white.opacity(0.58),location:1)
            ]),center:center,startRadius:0,endRadius:radius))
            lens.stroke(circle,with:.linearGradient(Gradient(colors:[
                .white,.mint.opacity(0.54),.white,.black.opacity(0.26),.white
            ]),startPoint:bounds.origin,endPoint:CGPoint(x:bounds.maxX,y:bounds.maxY)),lineWidth:1.8)
            if scene.time > 3.65 && touch == nil {
                let arm = min(10,radius*0.24)
                var cross = Path()
                cross.move(to:CGPoint(x:center.x-arm,y:center.y))
                cross.addLine(to:CGPoint(x:center.x+arm,y:center.y))
                cross.move(to:CGPoint(x:center.x,y:center.y-arm))
                cross.addLine(to:CGPoint(x:center.x,y:center.y+arm))
                lens.stroke(cross,with:.color(.black.opacity(0.84)),lineWidth:1.6)
            }
        }.environment(\.layoutDirection,.leftToRight)
    }
}
