import Foundation
@main struct Suite {
    static func main() throws {
        let original = Line(start:0,end:1350,original:"Room 17")
        var project = Session(title:"Test",media:"test.mov",duration:1400,hasVideo:true,source:"en",target:"ar",lines:[original],cursor:1400)
        try project.apply([original.id:"غرفة ١٧"],expected:[original.id])
        precondition(project.ready && project.complete)
        precondition(project.lines[0].reviewReason == nil)
        precondition(project.captions(bilingual:true).contains("00:00:00,000 --> 00:00:01,350\nRoom 17\nغرفة ١٧"))
        project.lines[0].translated = "غرفة ١٨"
        precondition(project.lines[0].reviewReason != nil)
        do { try project.apply([original.id:"Overwritten"],expected:[original.id]); fatalError("Replaced an existing translation") } catch {}
        let decoded = try JSONDecoder().decode(Session.self,from:JSONEncoder().encode(project))
        precondition(decoded == project)
        var d = TimestampDecoder(milliseconds:2000)
        for next in [50365,1,50415,50415,2,50465,50257] {
            var scores = [Float](repeating:-40,count:51866)
            scores[next] = 10
            scores[50360] = 99
            let token = try d.choose(scores)
            precondition(token == next)
        }
        let lines = d.lines(vocabulary:[Data(),Data("Hello".utf8),Data("World".utf8)],offset:5000)
        precondition(lines.count == 2 && lines[0].start == 5000 && lines[0].end == 6000 && lines[1].end == 7000)
        precondition(Languages.codes.count == 100 && Languages.codes[13] == "ar")
        print("Batch identity, manual edits, number checks, subtitles, language IDs and timestamp pairs verified")
    }
}
