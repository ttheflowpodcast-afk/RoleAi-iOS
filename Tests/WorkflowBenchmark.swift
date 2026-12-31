import Foundation
@main struct WorkflowBenchmark {
    static func main() throws {
        for count in [10,25,50,100,200,512] {
            var graph = WorkflowGraph()
            graph.nodes = [WorkflowNode(.audio)] + (1..<count).map { _ in WorkflowNode(.gain) }
            graph.links = zip(graph.nodes,graph.nodes.dropFirst()).map { NodeConnection(from:$0.0.id, to:$0.1.id, slot:0) }
            var samples:[Double] = []
            var sum = 0
            for _ in 0..<15 {
                let clock = ContinuousClock.now
                for _ in 0..<10 {
                    graph.layout()
                    sum += Int(graph.nodes.last!.position.x)
                }
                let t = clock.duration(to: .now).components
                samples.append((Double(t.seconds)*1e6+Double(t.attoseconds)/1e12)/10)
            }
            print(count, "median us", samples.sorted()[7], "sum",sum)
        }
    }
}
