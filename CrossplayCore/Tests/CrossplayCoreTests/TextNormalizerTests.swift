import Testing
@testable import CrossplayCore

@Suite("TextNormalizer")
struct TextNormalizerTests {
    @Test("title drops a remaster suffix after a dash", arguments: [
        ("Weird Fishes - 2009 Remaster", "weird fishes"),
        ("Weird Fishes - Remastered 2011", "weird fishes"),
        ("Come Together - Mono Version", "come together"),
        ("Hey Jude - Stereo", "hey jude"),
        ("Starman - 2012 Remaster - Single Version", "starman"),
    ])
    func dashSuffixes(input: String, expected: String) {
        #expect(TextNormalizer.title(input) == expected)
    }

    @Test("title drops bracketed remaster, deluxe and year groups", arguments: [
        ("Wish You Were Here (Remastered)", "wish you were here"),
        ("Heroes [2017 Remaster]", "heroes"),
        ("Born to Run (30th Anniversary Edition)", "born to run"),
        ("Song (Deluxe Version)", "song"),
        ("Song (Bonus Track)", "song"),
        ("Song (Album Version)", "song"),
        ("Song (1999)", "song"),
    ])
    func bracketedGroups(input: String, expected: String) {
        #expect(TextNormalizer.title(input) == expected)
    }

    @Test("title drops feature credits in brackets and after the title", arguments: [
        ("Song (feat. Someone)", "song"),
        ("Song [ft. Someone]", "song"),
        ("Song (featuring Someone Else)", "song"),
        ("Song feat. Someone", "song"),
        ("Song (feat. A) - 2011 Remaster", "song"),
    ])
    func featureCredits(input: String, expected: String) {
        #expect(TextNormalizer.title(input) == expected)
    }

    @Test("title keeps markers of a different recording", arguments: [
        ("Song (Live)", "song live"),
        ("Song - Live at Wembley", "song live at wembley"),
        ("Song (Acoustic)", "song acoustic"),
        ("Song (Radio Edit)", "song radio edit"),
        ("Song (Demo)", "song demo"),
        ("Song (Instrumental)", "song instrumental"),
        ("Song - Remix", "song remix"),
        ("Song - Live Remastered", "song live remastered"),
    ])
    func keepsRecordingMarkers(input: String, expected: String) {
        #expect(TextNormalizer.title(input) == expected)
    }

    @Test("title keeps a bracketed year that is not alone")
    func yearWithWords() {
        #expect(TextNormalizer.title("Song (2011 Mix)") == "song 2011 mix")
    }

    @Test("title keeps an all-decoration title instead of emptying it")
    func decorationOnly() {
        #expect(TextNormalizer.title("(1999)") == "1999")
    }

    @Test("folds diacritics, case and width")
    func folding() {
        #expect(TextNormalizer.title("Sigur Rós – Hoppípolla") == "sigur ros hoppipolla")
        #expect(TextNormalizer.title("ＡＢＣ Ｓｏｎｇ") == "abc song")
    }

    @Test("replaces ampersand with and and strips punctuation")
    func punctuation() {
        #expect(TextNormalizer.title("Rock & Roll, Part 2!") == "rock and roll part 2")
        #expect(TextNormalizer.title("Don’t Stop") == TextNormalizer.title("Don't Stop"))
    }

    @Test("collapses whitespace")
    func whitespace() {
        #expect(TextNormalizer.title("  a   b \t c ") == "a b c")
    }

    @Test("artist keeps only the primary artist", arguments: [
        ("Daft Punk, Pharrell Williams", "daft punk"),
        ("Simon & Garfunkel", "simon"),
        ("Calvin Harris x Rag'n'Bone Man", "calvin harris"),
        ("Artist feat. Guest", "artist"),
        ("Artist Featuring Guest", "artist"),
        ("Beyoncé", "beyonce"),
    ])
    func primaryArtist(input: String, expected: String) {
        #expect(TextNormalizer.artist(input) == expected)
    }

    @Test("artist matches across Spotify and Apple Music spellings")
    func artistAcrossSources() {
        #expect(TextNormalizer.artist("Tyler, The Creator") == TextNormalizer.artist("Tyler, The Creator & Guest"))
    }

    @Test("an x inside a name is not a separator")
    func xInsideName() {
        #expect(TextNormalizer.artist("Xavier Rudd") == "xavier rudd")
        #expect(TextNormalizer.artist("Jax Jones") == "jax jones")
    }
}

@Suite("TextNormalizer.album")
struct AlbumNormalizerTests {
    @Test("drops single, EP and edition suffixes", arguments: [
        ("Anti/Thesis: Vol. 3 - Single", "antithesis vol 3"),
        ("Anti/Thesis: Vol. 3 (Single)", "antithesis vol 3"),
        ("Some Record - EP", "some record"),
        ("Some Record (EP)", "some record"),
        ("In Rainbows (Deluxe Edition)", "in rainbows"),
        ("In Rainbows - Deluxe", "in rainbows"),
        ("Album (Expanded Edition)", "album"),
        ("Album [Remastered]", "album"),
        ("Album - 25th Anniversary Edition", "album"),
        ("Album (Bonus Edition)", "album"),
        ("Album - Bonus Edition", "album"),
        ("Album (2011 Remaster)", "album"),
    ])
    func suffixes(input: String, expected: String) {
        #expect(TextNormalizer.album(input) == expected)
    }

    @Test("keeps markers of a different release", arguments: [
        ("Album (Live)", "album live"),
        ("Album - Live at Wembley", "album live at wembley"),
        ("Album (Acoustic)", "album acoustic"),
        ("Album (Remixes)", "album remixes"),
        ("The Single", "the single"),
    ])
    func keeps(input: String, expected: String) {
        #expect(TextNormalizer.album(input) == expected)
    }

    @Test("keeps text that looks like a feature credit")
    func featureCredit() {
        #expect(TextNormalizer.album("Collab (feat. Friends)") == "collab feat friends")
    }

    @Test("an album equals its single listing")
    func singleListing() {
        #expect(TextNormalizer.album("Anti/Thesis: Vol. 3") == TextNormalizer.album("Anti/Thesis: Vol. 3 - Single"))
    }
}
