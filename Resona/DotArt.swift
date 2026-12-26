import SwiftUI

// All coordinates are local to a 100-point square. The silhouette, face,
// accessories and reflected highlights are separate vector layers.
enum DotArt {
    static func draw(_ canvas: inout GraphicsContext, index: Int, tint: Color, pose: DotPose) {
        let ink = Color(red:0.085,green:0.069,blue:0.15)
        let glow = tint.mix(with:.white,by:0.50)
        let dusk = tint.mix(with:ink,by:0.34)
        let coral = Color(red:1,green:0.35,blue:0.46)
        func oval(_ x: CGFloat,_ y: CGFloat,_ rx: CGFloat,_ ry: CGFloat) -> Path {
            Path(ellipseIn:CGRect(x:x-rx,y:y-ry,width:2*rx,height:2*ry))
        }
        let shadow = oval(50,92,29-pose.lift,3.6)
        canvas.fill(shadow,with:.radialGradient(Gradient(colors:[ink.opacity(0.26),ink.opacity(0)]),
            center:CGPoint(x:50,y:92),startRadius:0,endRadius:29))
        var c = canvas
        c.translateBy(x:50,y:53-pose.lift)
        c.rotate(by:.radians(Double(pose.lean)))
        c.scaleBy(x:1/pose.stretch,y:pose.stretch)
        c.translateBy(x:-50,y:-53)
        func fill(_ path: Path,_ color: Color) { c.fill(path,with:.color(color)) }
        func stroke(_ path: Path,_ color: Color,_ width: CGFloat) {
            c.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:width,lineCap:.round))
        }
        func curve(_ x: CGFloat,_ y: CGFloat,_ a: CGFloat,_ b: CGFloat,_ u: CGFloat,_ v: CGFloat) -> Path {
            var path = Path()
            path.move(to:CGPoint(x:x,y:y))
            path.addQuadCurve(to:CGPoint(x:u,y:v),control:CGPoint(x:a,y:b))
            return path
        }
        func gem(_ path: Path, _ x: CGFloat,_ y: CGFloat,_ radius: CGFloat) {
            let light = CGPoint(x:x+pose.light*radius*0.055,y:y)
            c.fill(path,with:.radialGradient(Gradient(colors:[glow,tint,tint,dusk]),
                center:light,startRadius:0,endRadius:radius))
            stroke(path,.white.opacity(0.24),0.6)
        }
        func star(_ x: CGFloat,_ y: CGFloat,_ radius: CGFloat) {
            var path = Path()
            path.move(to:CGPoint(x:x,y:y-radius))
            for i in 1...4 {
                let a = CGFloat(i)*CGFloat.pi/2
                path.addQuadCurve(to:CGPoint(x:x+radius*sin(a),y:y-radius*cos(a)),control:CGPoint(x:x,y:y))
            }
            fill(path,.white)
        }

        // Accessories behind the body.
        let sway = 2*pose.wave-1
        if index == 3 {
            gem(oval(50+sway*2,16,14,10),45,10,18)
            fill(oval(50,23,14,3.5),ink)
        } else if index == 6 {
            stroke(curve(49,28,49,16,53+sway,13),dusk,3)
            fill(oval(42+sway,15,10,5),Color(red:0.30,green:0.74,blue:0.40))
            fill(oval(60+sway,12,10,5),Color(red:0.56,green:0.88,blue:0.31))
            stroke(curve(53,14,60,12,65,12),.white.opacity(0.5),0.9)
        } else if index == 5 {
            for d: CGFloat in [-1,1] {
                let x = 50+d*(27+pose.joy*2)
                var ear = curve(x-12*d,30,x+3*d,5+sway*3,x+6*d,18)
                ear.addLine(to:CGPoint(x:x+7*d,y:44))
                ear.closeSubpath()
                gem(ear,x,12,33)
                fill(oval(x+1*d,26,3.6,6.9),coral.opacity(0.7))
            }
        }
        if index == 0 {
            for x: CGFloat in [33,67] { gem(oval(x,30,15.5,16),x-3,17,31) }
        }
        // Rounded lobes are generated with cubic arcs instead of a dense mesh.
        var body = Path()
        if index == 9 {
            body.move(to:CGPoint(x:50,y:87))
            body.addCurve(to:CGPoint(x:50,y:29),control1:CGPoint(x:-38,y:26),control2:CGPoint(x:35,y:4))
            body.addCurve(to:CGPoint(x:50,y:87),control1:CGPoint(x:65,y:4),control2:CGPoint(x:138,y:26))
            body.closeSubpath()
        } else if index == 4 {
            body.move(to:CGPoint(x:44,y:17))
            body.addQuadCurve(to:CGPoint(x:56,y:17),control:CGPoint(x:50,y:10))
            for (x,y,a,b) in [(CGFloat(87),CGFloat(47),CGFloat(69),CGFloat(33)),(87,59,93,53),
                              (56,87,70,75),(44,87,50,93),(13,59,30,75),(13,47,7,53),(44,17,31,31)] {
                body.addQuadCurve(to:CGPoint(x:x,y:y),control:CGPoint(x:a,y:b))
            }
            body.closeSubpath()
        } else {
            let petals = [0,9,5,0,0,0,0,12,6,0][index]
            if petals == 0 {
                body = oval(50,54,37,34)
            } else {
                let r: CGFloat = index == 8 ? 30 : (index == 1 ? 31.5 : 33)
                for i in 0..<petals {
                    let half = CGFloat.pi/CGFloat(petals)
                    let angle = CGFloat(i)*2*half
                    func point(_ angle: CGFloat,_ radius: CGFloat) -> CGPoint {
                        CGPoint(x:50+radius*sin(angle)*1.06,y:54-radius*cos(angle))
                    }
                    if i == 0 { body.move(to:point(angle-half,r)) }
                    let top = index == 8 || index == 1 ? 43.0 : 39.0
                    body.addQuadCurve(to:point(angle+half,r),control:point(angle,CGFloat(top)))
                }
                body.closeSubpath()
            }
        }
        gem(body,36,24,68)
        if index != 9 && index != 0 && index != 2 {
            stroke(curve(31,34,35,29,40,29),.white.opacity(0.42),2.1)
            fill(oval(27,38,1.5,1.5),.white.opacity(0.45))
        }
        if index == 2 {
            fill(oval(42+sway*3,23,26,7),ink)
            fill(oval(39+sway*3,18,20,9),ink)
            stroke(curve(24,18,32,12,43,14),.white.opacity(0.27),1.8)
            fill(oval(45+sway*3,23,4,2.2),glow)
        }
        if index == 0 || index == 8 {
            for d: CGFloat in [-1,1] {
                fill(oval(50+d*7,79,9,5.6),ink)
                fill(oval(50+d*8,77.5,4,1.5),.white.opacity(0.19))
            }
            fill(oval(50,79,3.3,3.4),ink.mix(with:.white,by:0.26))
        }
        let glasses = index == 4 || index == 9
        let eyeY: CGFloat = (index == 0 ? 30 : 48)-pose.voice*1.4
        if glasses || index == 7 {
            stroke(curve(46,eyeY,50,eyeY-3,54,eyeY),ink,2.5)
        }
        for d: CGFloat in [-1,1] {
            let x = 50+d*14+pose.look*0.4
            let open = d < 0 ? pose.eye : pose.rightEye
            if glasses {
                let lens = oval(x,eyeY,12.9,10.4)
                fill(lens,ink)
                stroke(curve(x-7,eyeY-3,x-4,eyeY-6,x+2,eyeY-6),.white.opacity(0.35),1.7)
                star(x+5,eyeY-4,1.7+1.2*pose.light)
            } else {
                if index == 0 || index == 8 {
                    fill(oval(x,eyeY,8.7,9.4),.white)
                    stroke(oval(x,eyeY,8.7,9.4),ink.opacity(0.08),0.8)
                }
                if open < 0.20 {
                    stroke(curve(x-4,eyeY+1,x,eyeY-3,x+4,eyeY+1),ink,2.2)
                } else {
                    let px = x + pose.look
                    let py = eyeY + pose.gaze
                    let h = (6.6+pose.voice)*open
                    fill(oval(px,py,5.2,h),ink)
                    fill(oval(px-1.3,py-h*0.37,1.65,1.7*open),.white)
                    fill(oval(px+1.9,py+h*0.35,0.91,0.92*open),.white.opacity(0.55))
                }
                if (index == 1 && d > 0) || index == 7 {
                    stroke(oval(x,eyeY,10.6,10.6),ink,1.8)
                    if index == 1 { stroke(curve(x+8,eyeY+7,x+10,eyeY+14,x+15,eyeY+13),ink,1.9) }
                }
            }
            let cheek = oval(50+d*21,eyeY+12,6.2,3.5)
            fill(cheek,coral.opacity(0.34+Double(pose.joy)*0.32))
            if index == 5 {
                for k: CGFloat in [0,4] {
                    stroke(curve(50+d*22,60+k,50+d*29,59+k,50+d*38,58+k*1.7),ink.opacity(0.7),1.1)
                }
            }
        }
        let lip: CGFloat = (index == 0 ? 49 : 60)+pose.gaze*0.4
        let mouth = max(pose.voice,pose.joy*0.72)
        if mouth > 0.07 {
            let h = 2+8*mouth
            fill(oval(50,lip+3,5+3*mouth,h),ink)
            fill(oval(50,lip+3+0.56*h,3.8+mouth,h*0.32),coral)
        } else {
            stroke(curve(45,lip,50,lip+6,55,lip),ink,2.25)
        }
        for d: CGFloat in [-1,1] {
            let up = d < 0 ? pose.joy*13 : 0
            let x = 50+d*((index == 9 ? 21 : 30)+up*0.58)
            let y = (index == 9 ? 65 : 70)+1.8*sway*d-up
            fill(oval(x,y+2,6.5,6.5),ink.opacity(0.12))
            gem(oval(x,y,6.2,6.8),x-2,y-4,11)
        }
        if pose.glint > 0.01 {
            star(14,32-5*pose.glint,6*pose.glint)
            star(87,22-3*pose.glint,4.6*pose.glint)
        }
    }
}
