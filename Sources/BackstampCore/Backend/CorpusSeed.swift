import Foundation

/// Seeded camera/lens/film data (unchanged since 1.x, so existing databases match).
public enum CorpusSeed {
    public static let filmVendors: [String] = [
        "Adox", "AgfaPhoto", "Bergger", "CineStill", "Dubblefilm", "Film Ferrania", "Film Washi",
        "Foma", "Fujifilm", "Harman", "Ilford", "JCH", "Kodak", "Konica", "Kosmo Foto",
        "Lomography", "Rollei", "Silberra", "Svema",
    ]

    /// (vendor, type)
    public static let filmTypes: [(String, String)] = [
        ("Adox", "CHS 100 II"), ("Adox", "CMS 20 II Pro"), ("Adox", "Color Mission 200"), ("Adox", "HR-50"),
        ("Adox", "Scala 160"), ("Adox", "Silvermax 100"),
        ("AgfaPhoto", "APX 100"), ("AgfaPhoto", "APX 400"),
        ("Bergger", "Pancro 400"),
        ("CineStill", "50D"), ("CineStill", "400D"), ("CineStill", "800T"), ("CineStill", "BwXX"),
        ("Dubblefilm", "Bubblegum 200"), ("Dubblefilm", "Monsoon 200"), ("Dubblefilm", "Moonstruck 200"),
        ("Dubblefilm", "Show 200"), ("Dubblefilm", "Sunstroke 200"),
        ("Film Ferrania", "Orto 50"), ("Film Ferrania", "P30 Alpha"), ("Film Ferrania", "P33"),
        ("Film Washi", "A 12"), ("Film Washi", "D 500"), ("Film Washi", "S 50"), ("Film Washi", "V 100"),
        ("Film Washi", "W 25"), ("Film Washi", "Z 400"),
        ("Foma", "Fomapan 100 Classic"), ("Foma", "Fomapan 200 Creative"), ("Foma", "Fomapan 400 Action"),
        ("Foma", "Fomapan R 100"), ("Foma", "Retropan 320 Soft"),
        ("Fujifilm", "C200"), ("Fujifilm", "Fujicolor 200"), ("Fujifilm", "Neopan 100 Acros II"),
        ("Fujifilm", "Provia 100F"), ("Fujifilm", "Superia X-TRA 400"), ("Fujifilm", "Velvia 50"),
        ("Fujifilm", "Velvia 100"), ("Fujifilm", "Astia 100F"), ("Fujifilm", "Neopan 1600"),
        ("Fujifilm", "Pro 160NS"), ("Fujifilm", "Pro 400H"), ("Fujifilm", "Provia 400X"),
        ("Fujifilm", "Reala 100"), ("Fujifilm", "Sensia 100"), ("Fujifilm", "Superia 100"),
        ("Fujifilm", "Superia 200"), ("Fujifilm", "Superia 400"), ("Fujifilm", "Superia 800"),
        ("Fujifilm", "Superia 1600"),
        ("Harman", "Phoenix 200"),
        ("Ilford", "Delta 100"), ("Ilford", "Delta 400"), ("Ilford", "Delta 3200"), ("Ilford", "FP4 Plus 125"),
        ("Ilford", "HP5 Plus 400"), ("Ilford", "Kentmere 100"), ("Ilford", "Kentmere 400"),
        ("Ilford", "Ortho Plus 80"), ("Ilford", "Pan F Plus 50"), ("Ilford", "SFX 200"), ("Ilford", "XP2 Super 400"),
        ("JCH", "Street Pan 400"),
        ("Kodak", "ColorPlus 200"), ("Kodak", "Ektachrome E100"), ("Kodak", "Ektar 100"), ("Kodak", "Gold 200"),
        ("Kodak", "Kodacolor 200"), ("Kodak", "Pro Image 100"), ("Kodak", "Portra 160"), ("Kodak", "Portra 400"),
        ("Kodak", "Portra 800"), ("Kodak", "T-Max 100"), ("Kodak", "T-Max 400"), ("Kodak", "T-Max P3200"),
        ("Kodak", "Tri-X 400"), ("Kodak", "UltraMax 400"), ("Kodak", "Ektachrome 100VS"), ("Kodak", "Ektachrome 200"),
        ("Kodak", "Kodachrome 25"), ("Kodak", "Kodachrome 64"), ("Kodak", "Kodachrome 200"), ("Kodak", "Plus-X 125"),
        ("Kodak", "Portra 160NC"), ("Kodak", "Portra 160VC"), ("Kodak", "Portra 400NC"), ("Kodak", "Portra 400VC"),
        ("Kodak", "Royal Gold 100"), ("Kodak", "Royal Gold 200"), ("Kodak", "Royal Gold 400"),
        ("Konica", "Centuria 100"), ("Konica", "Centuria 200"), ("Konica", "Centuria 400"), ("Konica", "Centuria 800"),
        ("Konica", "Centuria 1600"), ("Konica", "Monochrome VX 400"),
        ("Kosmo Foto", "Mono 100"),
        ("Lomography", "Berlin Kino 400"), ("Lomography", "Color Negative 100"), ("Lomography", "Color Negative 400"),
        ("Lomography", "Color Negative 800"), ("Lomography", "Earl Grey 100"), ("Lomography", "Lady Grey 400"),
        ("Lomography", "LomoChrome Color '92 400"), ("Lomography", "LomoChrome Metropolis"),
        ("Lomography", "LomoChrome Purple"), ("Lomography", "LomoChrome Turquoise"), ("Lomography", "Orca 100"),
        ("Lomography", "Potsdam Kino 100"), ("Lomography", "Redscale XR 50-200"),
        ("Rollei", "CN 200"), ("Rollei", "Infrared 400"), ("Rollei", "Ortho 25 Plus"), ("Rollei", "Retro 80S"),
        ("Rollei", "Retro 400S"), ("Rollei", "RPX 25"), ("Rollei", "RPX 100"), ("Rollei", "RPX 400"), ("Rollei", "Superpan 200"),
        ("Silberra", "Pan 100"), ("Silberra", "Pan 160"), ("Silberra", "Pan 200"), ("Silberra", "U200"), ("Silberra", "U400"),
        ("Svema", "Foto 100"), ("Svema", "Foto 200"), ("Svema", "Foto 400"),
    ]

    public static let cameraMakes: [String] = ["Canon", "Fujifilm", "Hasselblad", "Leica", "Nikon", "Olympus", "OM System", "Sony"]

    /// (make, model)
    public static let cameraModels: [(String, String)] = [
        ("Canon", "EOS R5"), ("Canon", "EOS R5 Mark II"), ("Canon", "EOS R6 Mark II"), ("Canon", "EOS R8"), ("Canon", "EOS R50"),
        ("Canon", "A-1"), ("Canon", "AE-1"), ("Canon", "AE-1 Program"), ("Canon", "F-1"), ("Canon", "New F-1"),
        ("Fujifilm", "X-T5"), ("Fujifilm", "X-T4"), ("Fujifilm", "X100VI"), ("Fujifilm", "X100V"), ("Fujifilm", "X-Pro3"), ("Fujifilm", "X-S20"),
        ("Fujifilm", "GFX 100S"), ("Fujifilm", "GFX 100S II"), ("Fujifilm", "GFX 50S II"),
        ("Hasselblad", "X2D 100C"), ("Hasselblad", "907X 50C"),
        ("Leica", "M11"), ("Leica", "M11-P"), ("Leica", "Q3"), ("Leica", "M6"), ("Leica", "M7"), ("Leica", "M-A"),
        ("Nikon", "Z6 III"), ("Nikon", "Z8"), ("Nikon", "Z9"), ("Nikon", "Z50 II"), ("Nikon", "Zf"), ("Nikon", "Zfc"),
        ("Nikon", "F3"), ("Nikon", "F100"), ("Nikon", "FM2"), ("Nikon", "FM2n"), ("Nikon", "FE2"), ("Nikon", "FA"),
        ("Olympus", "OM-1"), ("Olympus", "OM-10"), ("OM System", "OM-1 Mark II"), ("OM System", "OM-5"),
        ("Sony", "A7R V"), ("Sony", "A7 IV"), ("Sony", "A7C II"), ("Sony", "A7C R"), ("Sony", "ZV-E10 II"),
    ]

    public static let lenses: [String] = [
        "Canon RF 50mm f/1.8 STM", "Canon RF 35mm f/1.8 Macro IS STM", "Canon RF 85mm f/2 Macro IS STM",
        "Nikon Z 50mm f/1.8 S", "Nikon Z 35mm f/1.8 S",
        "Sony FE 50mm f/1.8", "Sony FE 35mm f/1.8",
        "Fujifilm XF 35mm f/1.4 R", "Fujifilm XF 23mm f/2 R WR", "Fujifilm XF 18-55mm f/2.8-4 R LM OIS",
        "Leica Summicron-M 35mm f/2 ASPH", "Leica Summicron-M 50mm f/2", "Voigtländer Nokton 35mm f/1.4",
    ]

    public static func seedCameraCorpus(_ db: Database) throws {
        for make in cameraMakes {
            try db.execute("INSERT OR IGNORE INTO corpus (category, value, is_builtin, use_count) VALUES ('camera_make', ?1, 1, 0)", [make])
        }
        for (make, model) in cameraModels {
            try db.execute("INSERT OR IGNORE INTO corpus (category, value, is_builtin, use_count, vendor) VALUES ('camera_model', ?1, 1, 0, ?2)", [model, make])
        }
        for lens in lenses {
            try db.execute("INSERT OR IGNORE INTO corpus (category, value, is_builtin, use_count) VALUES ('lens', ?1, 1, 0)", [lens])
        }
    }

    public static func seedFilmCorpus(_ db: Database) throws {
        for vendor in filmVendors {
            try db.execute("INSERT OR IGNORE INTO corpus (category, value, is_builtin, use_count) VALUES ('film_vendor', ?1, 1, 0)", [vendor])
        }
        for (vendor, type) in filmTypes {
            try db.execute("INSERT OR IGNORE INTO corpus (category, value, is_builtin, use_count, vendor) VALUES ('film_type', ?1, 1, 0, ?2)", [type, vendor])
        }
    }
}
