precondition(StudioProgress("8 / 24")?.label == "8/24")
precondition(StudioProgress("0%")?.completed == 0)
precondition(StudioProgress("100%")?.completed == 100)
precondition(StudioProgress("11/11")?.total == 11)
for invalid in ["","1/0","2/1","-1%","140%","12//20","file.wav","A · 11%","1/9223372036854775807"] {
    precondition(StudioProgress(invalid) == nil)
}
print("Stage progress, bounds and private label filtering passed")

precondition(StudioMemory(footprint: 0, physical: 1) == nil)
precondition(StudioMemory(footprint: 1, physical: 0) == nil)
precondition(StudioMemory(footprint: 10, physical: 9) == nil)
precondition(StudioMemory(footprint: 2 << 30, physical: 8 << 30)?.fraction == 0.25)
precondition(StudioMemory(footprint: 8 << 30, physical: 8 << 30)?.fraction == 1)
print("App footprint ratios and invalid readings passed")
