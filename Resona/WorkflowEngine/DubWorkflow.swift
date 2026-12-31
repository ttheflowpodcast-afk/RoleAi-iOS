import Foundation

enum DubWorkflow: String, CaseIterable, Identifiable {
    case project = "Project dialogue"
    case check = "Full review"
    case translate = "Translate project"
    case subtitles = "Export subtitles"
    case produce = "Translate and export video"
    case movie = "Export dubbed video"
    var id: Self { self }

    func available(_ project: DubProject, installed: Set<DubPack>) -> Bool {
        switch self {
        case .movie, .produce: return project.movie != nil
        case .check: return graph(project, installed: installed).nodes.count > 2
        default: return true
        }
    }

    func graph(_ project: DubProject, installed: Set<DubPack>) -> WorkflowGraph {
        var graph = WorkflowGraph()
        graph.name = rawValue
        var previous: UUID?
        func chain(_ step: StepKind, _ values: [String:String] = [:]) {
            var node = WorkflowNode(step)
            node.values.merge(values) { _, new in new }
            if let previous { graph.links.append(NodeConnection(from: previous, to: node.id, slot: 0)) }
            previous = node.id
            graph.nodes.append(node)
        }
        chain(.projectLines)
        if self == .check || self == .translate || self == .produce {
            if project.video != nil && installed.contains(.qwen) && DubRecognition.qwenLanguage(project.source) != nil &&
                project.recognition != DubRecognition.qwen.rawValue { chain(.verifySpeech) }
            if (self == .translate || self == .produce) && project.source != project.target { chain(.translate, ["Target language":project.target]) }
            if installed.contains(.marks) { chain(.punctuation) }
            if installed.contains(.proof) { chain(.proofread) }
        }
        switch self {
        case .movie, .produce: chain(.dubMovie)
        case .subtitles: chain(.captions)
        default: chain(.reviewOutput)
        }
        graph.layout()
        return graph
    }
}
