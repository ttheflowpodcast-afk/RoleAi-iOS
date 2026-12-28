import SwiftUI

/// A read-through map for arbitrary classes. A tap edits the source object.
/// Dragging updates only position, leaving extension properties and links intact.
struct ComfyMap:View {
    let document:ComfyDocument
    let arabic:Bool
    let edit:(String) -> Void
    let move:(String,CGPoint) -> Void
    @State private var zoom:Double = 0.7
    @State private var dragging:String?
    @GestureState private var delta:CGSize = .zero

    private struct Layout {
        let centers:[String:CGPoint]
        let size:CGSize

        init(_ items:[ComfyDocument.Item]) {
            var positions = [String:CGPoint]()
            var columns = [String:Int]()
            var rows = [Int:Int]()
            for item in items {
                let column = (item.inputs.compactMap { columns[$0] }.max() ?? -1)+1
                let row = rows[column,default:0]
                rows[column] = row+1
                columns[item.id] = column
                positions[item.id] = item.position ?? CGPoint(x:column*295,y:row*128)
            }
            let minX = positions.values.map(\.x).min() ?? 0
            let minY = positions.values.map(\.y).min() ?? 0
            let origin = CGPoint(x:148-minX,y:80-minY)
            centers = positions.mapValues { CGPoint(x:$0.x+origin.x,y:$0.y+origin.y) }
            size = CGSize(width:min(100000,(positions.values.map(\.x).max() ?? 0)-minX+296),
                          height:min(100000,(positions.values.map(\.y).max() ?? 0)-minY+160))
        }
    }

    var body:some View {
        let layout = Layout(document.items)
        let scale = CGFloat(zoom)
        let links = document.items.flatMap { item in item.inputs.map { ($0,item.id) } }
        let moving = dragging
        let translation = delta
        var centers = layout.centers
        if let moving,let point = centers[moving] {
            centers[moving] = CGPoint(x:point.x+translation.width/scale,y:point.y+translation.height/scale)
        }
        let positions = centers
        return VStack(spacing:0) {
            ScrollView([.horizontal,.vertical]) {
                ZStack(alignment:.topLeading) {
                    Canvas { context,area in
                        for (from,to) in links {
                            guard let a = positions[from],let b = positions[to] else { continue }
                            var line = Path()
                            line.move(to:CGPoint(x:(a.x+108)*scale,y:a.y*scale))
                            line.addCurve(to:CGPoint(x:(b.x-108)*scale,y:b.y*scale),
                                          control1:CGPoint(x:(a.x+186)*scale,y:a.y*scale),
                                          control2:CGPoint(x:(b.x-186)*scale,y:b.y*scale))
                            context.stroke(line,with:.color(.teal),lineWidth:2)
                        }
                    }
                    ForEach(document.items) { item in
                        if let center = positions[item.id] {
                            Button { edit(item.id) } label: {
                                VStack(alignment:.leading,spacing:5) {
                                    Text(item.name).font(.headline).lineLimit(1)
                                    Text("#"+item.id).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal,12).frame(width:216*scale,height:max(54,80*scale),alignment:.leading)
                                .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:16))
                            }
                            .buttonStyle(.plain)
                            .simultaneousGesture(press(item,scale:scale),including:item.position == nil ? .subviews : .all)
                            .position(x:center.x*scale,y:center.y*scale)
                        }
                    }
                }
                .frame(width:layout.size.width*scale,height:layout.size.height*scale)
            }.studioScrollFade()
            .environment(\.layoutDirection,.leftToRight)
            .background(Color(uiColor:.systemGroupedBackground))
            HStack {
                Image(systemName:"minus.magnifyingglass")
                Slider(value:$zoom,in:0.4...1.6).accessibilityLabel(arabic ? "التكبير" : "Zoom")
                Image(systemName:"plus.magnifyingglass")
            }.padding(.horizontal,20).padding(.vertical,10)
            Text(arabic ? "اضغط لتحرير العقدة. اضغط مطولًا لسحب عقدة ذات موضع محفوظ." :
                "Tap to edit. Hold and drag a node with a saved position to move it.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
        }
        .navigationTitle("ComfyUI")
    }

    private func press(_ item:ComfyDocument.Item,scale:CGFloat) -> some Gesture {
        LongPressGesture(minimumDuration:0.3).sequenced(before:DragGesture(minimumDistance:0,coordinateSpace:.global))
            .updating($delta) { phase,offset,_ in
                if case .second(true,let drag?) = phase { offset = drag.translation }
            }
            .onChanged { phase in
                if case .second(true,_) = phase { dragging = item.id }
            }
            .onEnded { phase in
                dragging = nil
                guard let start = item.position,case .second(true,let drag?) = phase else { return }
                move(item.id,CGPoint(x:start.x+drag.translation.width/scale,y:start.y+drag.translation.height/scale))
            }
    }
}
