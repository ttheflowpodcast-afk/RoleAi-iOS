precondition(StudioProgress("8 / 24")?.label == "8/24")
precondition(StudioProgress("0%")?.completed == 0)
precondition(StudioProgress("100%")?.completed == 100)
precondition(StudioProgress("11/11")?.total == 11)
for invalid in ["","1/0","2/1","-1%","140%","12//20","file.wav","A · 11%","1/9223372036854775807"] {
    precondition(StudioProgress(invalid) == nil)
}
print("Stage progress, bounds and private label filtering passed")
