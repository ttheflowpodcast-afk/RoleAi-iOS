for lang in Language.allCases {
    for key in ["Home","Recording","Waveform","Customize Resona","Sign in with Google","Sign out","Sign out?","Account","Restore tools","Sample","Voice conversion","Get started","Choose audio","Browse files","Record now","Select audio or video","Playback position","Pause","Pin to tab bar","Unpin","Pin hint","Recording saved","Importing audio","Imported","Import stopped","Converted files","First 5 minutes used","Playback only","Voices","Language","Share Dot","Tools"] {
        precondition(Language.rows[key]?.count == Language.allCases.count)
        precondition(!lang.text(key).isEmpty)
    }
}
precondition(Language.ar.arabic && !Language.fr.arabic)
precondition(Portrait.count == 22)
print("Resona language and portrait catalogs passed")
