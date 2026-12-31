import SwiftUI
import UIKit

extension WireType {
    var color:Color {
        switch self {
        case .model:.purple
        case .audio,.asset,.waveform,.segment:.green
        case .string,.lyrics,.transcript:.blue
        case .conditioning,.embedding:.orange
        case .latent:.pink
        case .voice:.cyan
        default:.secondary
        }
    }
}

struct NodeCanvasView:View {
    @Bindable var p:MusicProject
    let space:Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var deleting = false
    var body:some View {
        GeometryReader { proxy in
            let size = proxy.size
            let camera = p.graph.camera
            let visible = CGRect(origin:.zero,size:size).insetBy(dx:-40,dy:-40)
            let nodes = Dictionary(uniqueKeysWithValues:p.graph.nodes.map { ($0.id,$0) })
            ZStack(alignment:.topLeading) {
                Canvas { context,area in
                    if p.graph.grid {
                        var spacing = 26*camera.zoom
                        while spacing<16 { spacing *= 2 }
                        let origin = camera.screen(.zero,area)
                        var dots = Path()
                        for x in stride(from:origin.x.truncatingRemainder(dividingBy:spacing),to:area.width,by:spacing) {
                            for y in stride(from:origin.y.truncatingRemainder(dividingBy:spacing),to:area.height,by:spacing) {
                                dots.addEllipse(in:CGRect(x:x,y:y,width:1.8,height:1.8))
                            }
                        }
                        context.fill(dots,with:.color(.secondary.opacity(0.22)))
                    }
                    for edge in p.graph.links {
                        guard let a = nodes[edge.from],let b = nodes[edge.to] else { continue }
                        let start = camera.screen(a.port(nil),area)
                        let end = camera.screen(b.port(edge.slot),area)
                        guard CGRect(x:min(start.x,end.x),y:min(start.y,end.y),width:abs(start.x-end.x)+1,height:abs(start.y-end.y)+1).intersects(visible) else { continue }
                        let active = p.states[b.id] == "Processing" || p.states[b.id] == "Loading model"
                        if a.position.x == b.position.x && b.position.y >= a.position.y + a.height + 40 &&
                            a.kind.output == .transcript && edge.slot == 0 {
                            let middle = camera.screen(CGPoint(x:a.position.x,y:a.position.y+a.height+22),area)
                            dialogueLink(&context,start,end,middle.y,camera.zoom,a.kind.output.color,active)
                        } else {
                            draw(&context,start,end,a.kind.output.color,active:active)
                        }
                    }
                    if let port = p.pending,let node = nodes[port.id],let cursor = p.cursor {
                        let origin = camera.screen(node.port(port.slot),area)
                        draw(&context,port.slot == nil ? origin:cursor,port.slot == nil ? cursor:origin,.teal,active:true)
                    }
                }
                ForEach(p.graph.nodes) { node in
                    let point = camera.screen(node.position,size)
                    let rect = CGRect(x:point.x,y:point.y,width:WorkflowNode.width*camera.zoom,height:node.height*camera.zoom)
                    if rect.intersects(visible) {
                        card(node,camera.zoom)
                            .frame(width:WorkflowNode.width,height:node.height)
                            .scaleEffect(camera.zoom)
                            .frame(width:rect.width,height:rect.height)
                            .matchedGeometryEffect(id:node.id,in:space,properties:.frame)
                            .position(x:rect.midX,y:rect.midY)
                            .transition(reduced ? .opacity : .scale(scale:0.94).combined(with:.opacity))
                    }
                }
                CanvasTouch(p:p)
                if p.graph.map {
                    Canvas { ctx,area in
                        let box = p.graph.bounds()
                        guard !box.isNull else { return }
                        let scale = min(area.width/box.width,area.height/box.height)
                        for n in p.graph.nodes {
                            let r = CGRect(x:(n.position.x-box.minX)*scale,y:(n.position.y-box.minY)*scale,
                                           width:WorkflowNode.width*scale,height:n.height*scale)
                            ctx.fill(Path(r),with:.color(n.kind.output.color))
                        }
                        let origin = camera.world(.zero,size)
                        let view = CGRect(x:(origin.x-box.minX)*scale,y:(origin.y-box.minY)*scale,
                                          width:size.width*scale/camera.zoom,height:size.height*scale/camera.zoom)
                        ctx.stroke(Path(view),with:.color(.primary),lineWidth:1)
                    }.frame(width:100,height:65).clipped().padding(9).glassEffect(in:RoundedRectangle(cornerRadius:15))
                        .padding(8).allowsHitTesting(false)
                }
                contextual.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom).padding(8)
            }.environment(\.layoutDirection,.leftToRight)
                .onAppear { p.size = size; if p.fitOnOpen { p.focus() } }
                .onChange(of:size) { _,new in p.size = new }
        }.clipped()
    }

    private func dialogueLink(_ ctx: inout GraphicsContext, _ start: CGPoint, _ end: CGPoint,
                              _ mid: CGFloat, _ scale: CGFloat, _ color: Color, _ active: Bool) {
        let right = start.x + 31*scale, left = end.x - 31*scale
        let radius = 15*scale
        var path = Path()
        path.move(to: start)
        path.addArc(tangent1End: CGPoint(x:right, y:start.y), tangent2End: CGPoint(x:right, y:mid), radius: radius)
        path.addArc(tangent1End: CGPoint(x:right, y:mid), tangent2End: CGPoint(x:left, y:mid), radius: radius)
        path.addArc(tangent1End: CGPoint(x:left, y:mid), tangent2End: CGPoint(x:left, y:end.y), radius: radius)
        path.addArc(tangent1End: CGPoint(x:left, y:end.y), tangent2End: end, radius: radius)
        path.addLine(to:end)
        let x = (right + left)/2
        path.move(to: CGPoint(x:x+4, y:mid-4))
        path.addLine(to: CGPoint(x:x-2, y:mid))
        path.addLine(to: CGPoint(x:x+4, y:mid+4))
        ctx.stroke(path,with:.color(color.opacity(active ? 1:0.75)),style:StrokeStyle(lineWidth:active ? 3:2,lineCap:.round,lineJoin:.round))
    }

    private func draw(_ ctx:inout GraphicsContext,_ a:CGPoint,_ b:CGPoint,_ color:Color,active:Bool) {
        let reach = max(22,abs(b.x-a.x)*0.45)
        var path = Path()
        path.move(to:a)
        path.addCurve(to:b,control1:CGPoint(x:a.x+reach,y:a.y),control2:CGPoint(x:b.x-reach,y:b.y))
        ctx.stroke(path,with:.color(color.opacity(active ? 1:0.8)),style:StrokeStyle(lineWidth:active ? 3:2,lineCap:.round))
        if abs(b.x-a.x) > 35 {
            let center = CGPoint(x:(a.x+b.x)/2,y:(a.y+b.y)/2)
            let angle = atan2(b.y-a.y,b.x-a.x-reach)
            var arrow = Path()
            for offset in [CGFloat(-0.55),CGFloat(0.55)] {
                arrow.move(to:center)
                arrow.addLine(to:CGPoint(x:center.x-7*cos(angle+offset),y:center.y-7*sin(angle+offset)))
            }
            ctx.stroke(arrow,with:.color(color),lineWidth:2)
        }
    }

    @ViewBuilder private var contextual:some View {
        if p.pending != nil {
            HStack {
                Button(p.t("Compatible nodes"),systemImage:"plus") { p.panel = .library }
                Button(p.t("Cancel")) { p.pending = nil;p.cursor = nil }
            }.padding(.horizontal).frame(minHeight:44).glassEffect()
        } else if !p.selected.isEmpty {
            HStack(spacing:16) {
                Button(p.t("Run branch"),systemImage:"play") { p.enqueue(p.selected.first) }.disabled(p.selected.count != 1)
                Menu {
                    Button(p.t("Copy")) { p.copy() }
                    Button(p.t("Duplicate")) { p.copy();p.paste() }
                    Button(p.t("Group")) { p.group(UUID()) }.disabled(p.selected.count<2)
                    Button(p.t("Ungroup")) { p.group(nil) }
                    Button(p.t("Delete"),role:.destructive) { deleting = true }
                } label: { Image(systemName:"ellipsis.circle").frame(width:44,height:44) }
                Button { p.selected = []; p.multi = false } label: { Image(systemName:"xmark").frame(width:44,height:44) }
                    .accessibilityLabel(p.t("Cancel"))
            }.padding(.horizontal,12).glassEffect()
                .confirmationDialog(p.t("Delete"),isPresented:$deleting) {
                    Button(p.t("Delete"),role:.destructive) { p.remove() }
                }
        }
    }
    private func card(_ node:WorkflowNode,_ zoom:CGFloat) -> some View {
        let state = p.states[node.id] ?? "Idle"
        let active = ["Loading model","Processing"].contains(state)
        let color = node.kind.output.color
        let selected = p.selected.contains(node.id)
        return ZStack {
            RoundedRectangle(cornerRadius:21,style:.continuous).fill(Color(uiColor:.secondarySystemGroupedBackground))
                .shadow(color:.black.opacity(selected ? 0.12:0.045),radius:selected ? 9:4,y:3)
            RoundedRectangle(cornerRadius:21,style:.continuous)
                .stroke(state == "Failed" ? Color.red : active ? color : Color.teal,lineWidth:active || selected || state == "Failed" ? 2.5:0)
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:7) {
                    Image(systemName:node.kind.symbol).foregroundStyle(color)
                    Text(p.t(node.kind.title)).font(.system(size:zoom < 0.55 ? 21:16,weight:.semibold)).minimumScaleFactor(0.64).lineLimit(1)
                    Spacer(minLength:0)
                    if node.group != nil { Image(systemName:"square.stack").font(.caption) }
                    Image(systemName:node.collapsed ? "chevron.down":"chevron.up").font(.caption)
                }.frame(height:34)
                if !node.collapsed {
                    if zoom >= 0.5 {
                        if node.kind.inputs.isEmpty {
                            Text(node.values.sorted { $0.key<$1.key }.map(\.value).filter{ !$0.isEmpty }.joined(separator:" · "))
                                .lineLimit(2).font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            ForEach(node.kind.inputs.indices,id:\.self) { i in
                                Text(p.t(node.kind.inputs[i].name)).lineLimit(1).font(.subheadline)
                                    .foregroundStyle(.secondary).frame(height:43)
                            }
                        }
                    }
                    Spacer(minLength:0)
                    HStack {
                        if active { ProgressView().controlSize(.small) }
                        Text(p.t(node.bypass ? "Bypassed":state)).lineLimit(1).font(.caption.weight(.medium))
                        Spacer()
                        if !node.kind.inputs.isEmpty {
                            Text(node.values.keys.sorted().compactMap{node.values[$0]}.joined(separator:" · ")).lineLimit(1).font(.caption.monospacedDigit())
                        }
                    }.foregroundStyle(.secondary)
                }
            }.padding(.horizontal,21).padding(.vertical,8)
            if !node.collapsed {
                ForEach(node.kind.inputs.indices,id:\.self) { i in
                    port(node.kind.inputs[i].type,MusicPort(id:node.id,slot:i))
                        .position(x:0,y:66+CGFloat(i)*48)
                }
            }
            port(node.kind.output,MusicPort(id:node.id)).position(x:WorkflowNode.width,y:node.collapsed ? 32:66)
        }.accessibilityElement(children:.ignore).accessibilityLabel(p.t(node.kind.title)+" · "+p.t(state))
            .accessibilityAddTraits(.isButton).accessibilityAction { p.panel = .inspect(node.id) }
    }
    private func port(_ type:WireType,_ port:MusicPort) -> some View {
        Image(systemName:type.symbol).font(.system(size:11,weight:.semibold))
            .frame(width:24,height:24).background(Color(uiColor:.systemBackground),in:Circle())
            .overlay(Circle().stroke(type.color,lineWidth:p.pending == port ? 5:2))
    }
}

private struct CanvasTouch:UIViewRepresentable {
    let p:MusicProject
    func makeUIView(context:Context) -> UIView {
        let view = UIView()
        let c = context.coordinator
        let tap = UITapGestureRecognizer(target:c,action:#selector(Coordinator.tap(_:)))
        let double = UITapGestureRecognizer(target:c,action:#selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        tap.require(toFail:double)
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(double)
        view.addGestureRecognizer(UILongPressGestureRecognizer(target:c,action:#selector(Coordinator.hold(_:))))
        let pan = UIPanGestureRecognizer(target:c,action:#selector(Coordinator.pan(_:)))
        pan.delegate = c
        let pinch = UIPinchGestureRecognizer(target:c,action:#selector(Coordinator.pinch(_:)))
        pinch.delegate = c
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(pinch)
        return view
    }
    func updateUIView(_ uiView:UIView,context:Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(p) }

    @MainActor final class Coordinator:NSObject,UIGestureRecognizerDelegate {
        let p:MusicProject
        var moving = false
        var linking = false
        var anchor = CGPoint.zero
        var pinchAnchor:CGPoint?
        var snapped:MusicPort?
        init(_ p:MusicProject) { self.p = p }

        func gestureRecognizer(_ g:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer) -> Bool {
            (g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer) || (g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
        }
        func hit(_ point:CGPoint) -> WorkflowNode? {
            let world = p.graph.camera.world(point,p.size)
            return p.graph.nodes.last { CGRect(origin:$0.position,size:CGSize(width:WorkflowNode.width,height:$0.height)).contains(world) }
        }
        func port(_ point:CGPoint,snap:Bool = false) -> MusicPort? {
            let cam = p.graph.camera
            guard cam.zoom >= 0.46 else { return nil }
            var best:MusicPort?
            var radius:CGFloat = snap ? 32:22
            for n in p.graph.nodes.reversed() {
                let slots:[Int?] = [nil]+(n.collapsed ? []:n.kind.inputs.indices.map { Optional($0) })
                for slot in slots {
                    if snap,let start = p.pending {
                        guard start.id != n.id,(start.slot == nil) != (slot == nil),let src = p.graph.node(start.id) else { continue }
                        if let slot,src.kind.output != n.kind.inputs[slot].type { continue }
                        if let input = start.slot,n.kind.output != src.kind.inputs[input].type { continue }
                    }
                    let screen = cam.screen(n.port(slot),p.size)
                    let distance = hypot(screen.x-point.x,screen.y-point.y)
                    if distance < radius { best = MusicPort(id:n.id,slot:slot);radius = distance }
                }
            }
            return best
        }
        @objc func tap(_ g:UITapGestureRecognizer) {
            let point = g.location(in:g.view)
            if let port = port(point) { p.port(port); return }
            if let n = hit(point) {
                let world = p.graph.camera.world(point,p.size)
                if p.graph.camera.zoom < 0.46 { p.focus([n.id]);return }
                if world.x-n.position.x > 178 && world.y-n.position.y < 44 {
                    p.update(n.id) { $0.collapsed.toggle() }
                } else if p.multi { p.select(n) }
                else { p.select(n);p.panel = .inspect(n.id) }
            } else { p.selected = [];p.pending = nil }
        }
        @objc func doubleTap(_ g:UITapGestureRecognizer) {
            let node = hit(g.location(in:g.view))
            withAnimation(UIAccessibility.isReduceMotionEnabled ? nil:.snappy(duration:0.28)) {
                p.focus(node.map { [$0.id] } ?? [])
            }
        }
        @objc func hold(_ g:UILongPressGestureRecognizer) {
            guard g.state == .began else { return }
            Touch.tap(0.8)
            if let n = hit(g.location(in:g.view)) { p.select(n);p.multi = true }
            else { p.panel = .library }
        }
        @objc func pan(_ g:UIPanGestureRecognizer) {
            let pt = g.location(in:g.view)
            let delta = g.translation(in:g.view)
            g.setTranslation(.zero,in:g.view)
            if g.state == .began {
                let start = CGPoint(x:pt.x-delta.x,y:pt.y-delta.y)
                anchor = p.graph.camera.world(start,p.size)
                if g.numberOfTouches == 1 {
                    if let source = port(start) { p.pending = source;linking = true }
                    else if let n = hit(start) { p.beginMove(n);moving = true }
                }
            }
            if g.numberOfTouches > 1 || pinchAnchor != nil {
                if moving { p.endMove(true);moving = false }
                if linking { p.pending = nil;p.cursor = nil;linking = false }
            }
            let zoom = p.graph.camera.zoom
            if (moving || linking) && g.state == .changed {
                func edge(_ x:CGFloat,_ maxX:CGFloat) -> CGFloat { x < 25 ? -4 : x > maxX-25 ? 4:0 }
                p.graph.camera.center.x += edge(pt.x,p.size.width)/zoom
                p.graph.camera.center.y += edge(pt.y,p.size.height)/zoom
            }
            if moving {
                let pos = p.graph.camera.world(pt,p.size)
                p.drag(CGSize(width:pos.x-anchor.x,height:pos.y-anchor.y))
            } else if linking {
                let target = port(pt,snap:true)
                if target != nil && target != snapped { Touch.tap(0.4) }
                snapped = target
                if let target,let n = p.graph.node(target.id) { p.cursor = p.graph.camera.screen(n.port(target.slot),p.size) }
                else { p.cursor = pt }
            } else if pinchAnchor == nil {
                p.graph.camera.center.x -= delta.x/zoom
                p.graph.camera.center.y -= delta.y/zoom
            }
            if [.ended,.cancelled,.failed].contains(g.state) {
                if moving { p.endMove(g.state != .ended) }
                if linking {
                    if g.state == .ended,let snapped { p.port(snapped) }
                    else { p.pending = nil }
                    p.cursor = nil
                }
                moving = false; linking = false; snapped = nil
                p.scheduleSave()
            }
        }
        @objc func pinch(_ g:UIPinchGestureRecognizer) {
            let point = g.location(in:g.view)
            if g.state == .began { pinchAnchor = p.graph.camera.world(point,p.size) }
            if [.ended,.cancelled,.failed].contains(g.state) { pinchAnchor = nil;p.scheduleSave();return }
            guard let origin = pinchAnchor else { return }
            let zoom = max(0.025,min(3,p.graph.camera.zoom*g.scale))
            g.scale = 1
            p.graph.camera = StudioCamera(center:CGPoint(x:origin.x-(point.x-p.size.width/2)/zoom,
                                                         y:origin.y-(point.y-p.size.height/2)/zoom),zoom:zoom)
        }
    }
}
