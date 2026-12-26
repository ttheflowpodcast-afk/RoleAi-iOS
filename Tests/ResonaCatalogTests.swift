for lang in Language.allCases {
    for key in ["Home","Voice conversion","Get started","Voices","Language","Share Dot","Tools"] {
        precondition(Language.rows[key]?.count == Language.allCases.count)
        precondition(!lang.text(key).isEmpty)
    }
}
precondition(Language.ar.arabic && !Language.fr.arabic)
precondition(Portrait.count == 22)
print("Resona language and portrait catalogs passed")
