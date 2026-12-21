// Concatenate SpeechContext.swift and AudioReadPlan.swift before this file.
let audio = (0..<1040).map { Float($0+1) }
var input = [Float](repeating:0,count:896)
input[640] = 123
SpeechContext.fill(&input,audio:audio,offset:0)
precondition(input[0..<64].allSatisfy { $0 == 0 })
precondition(input[64] == 1 && input[575] == 512 && input[576] == 511 && input[639] == 448)
SpeechContext.fill(&input,audio:audio,offset:512)
precondition(input[0] == 449 && input[64] == 513 && input[640] == 123)
SpeechContext.fill(&input,audio:audio,offset:1024)
precondition(input[79] == 1040 && input[80] == 0 && input[639] == 0)
var activity = [Float](repeating:0,count:45)
precondition(SpeechContext.penalties(activity).isEmpty)
for i in 12..<21 { activity[i] = 1 }
let penalties = SpeechContext.penalties(activity)
precondition(penalties[7] > 0 && penalties[8] == 0 && penalties[24] == 0 && penalties[25] > 0)
print("VAD context, mirrored padding, state, incomplete frames and margins passed")
