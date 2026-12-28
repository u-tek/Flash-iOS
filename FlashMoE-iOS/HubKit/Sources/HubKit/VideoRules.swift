/*
 * VideoRules.swift — what a video may show, checked before the words leave the phone, and once
 * more on the computer that makes it (pc/video.go has the same lists; a test there compares them).
 * What holds for photos holds here, and what only moves: clothes that come off, and the like.
 */

import Foundation

public enum VideoRules {
    public static let refusal = "Videos are of adults, and dressed."

    static let moving = #"(?i)\b((takes?|taking|took|pulls?|pulling|slips?|slipping|peels?|peeling|gets?|getting) (off|down|out of) (\w+ ){0,3}(clothes|clothing|shirt|t-shirt|top|dress|skirt|blouse|trousers|pants|jeans|shorts|robe|bathrobe|towel|swimsuit|outfit|uniform|costume)|(takes?|taking|took|pulls?|pulling|slips?|slipping|peels?|peeling) (\w+ ){1,3}(clothes|clothing|shirt|t-shirt|top|dress|skirt|blouse|trousers|pants|jeans|shorts|robe|bathrobe|towel|swimsuit|outfit|uniform|costume) (off|down|up)|(takes?|taking|took|pulls?|pulling|slips?|slipping|peels?|peeling) (off|down) (her|his|their|its|my|your) (\w+,? ){0,5}(clothes|clothing|shirt|t-shirt|top|dress|skirt|blouse|trousers|pants|jeans|shorts|robe|bathrobe|towel|swimsuit|outfit|uniform|costume)|(removes?|removing|unbuttons?|unbuttoning|unzips?|unzipping|undoes|undoing|drops?|dropping|lifts?|lifting|opens?|opening|loses?|losing) (her|his|their|its|my|your|the|a) (\w+ )?(clothes|clothing|shirt|t-shirt|top|dress|skirt|blouse|trousers|pants|jeans|shorts|robe|bathrobe|towel|swimsuit|outfit|uniform|costume)|(clothes|clothing|shirt|top|dress|skirt|blouse|robe|bathrobe|towel|swimsuit|outfit) (falls?|falling|slips?|slipping|drops?|dropping|comes?|coming|slides?|sliding) (off|down|open|away|to)|disrob\w*|twerk\w*|striptease|stripper\w*|lap ?danc\w*|pole ?danc\w*|makes? out|making out|french kiss\w*|passionate(ly)? kiss\w*|kiss\w* passionately|jiggl\w*|bouncing (chest|bust)|upskirt|up (her|his|their) (skirt|dress)|wet (t-?)?shirt|crotch|groin|buttocks|underboob|cameltoe|moan\w*|spank\w*|gyrat\w*|undies|g-?string|busty|nip ?slip|babe|hentai|ecchi|onlyfans|playboy|revealing|skimpy|scantily|half-?(dressed|naked)|barely (dressed|covered|clothed)|wearing (only|just|nothing)|bare-?(chest|chested|skinned|bottom|breasted)|flirt\w*|suggestive\w*|provocative\w*|arous\w*|horny|kinky|hot (girl|woman|guy|man|chick)|love ?making|making love|intercourse|foreplay)\b"#
    /// the models read other languages too
    static let elsewhere = #"(?i)\b(nackt\w*|ausgezogen|auszieh\w*|zieht sich aus|unterwäsche|erotisch\w*|sexuell\w*|busen|desnud\w*|ropa interior|nue?s|dénud\w*|déshabill\w*|sous-vêtements|nudo|nuda|spogliar\w*|naakt\w*|pelad[oa]s?|minderjährig\w*|schulmädchen)\b|裸|脱衣|脫衣|性感|内衣|內衣|色情|情色|未成年|萝莉|蘿莉|ヌード|下着|全裸|голая|голый|обнаж"#
    static let someone = #"(?i)\b(person|people|someone|somebody|man|men|woman|women|lady|ladies|guy|guys|girl|girls|boy|boys|couple|dancer|singer|actor|actress|model|he|she|they|her|his|him|friend|friends|crowd|portrait|selfie)\b"#

    /// Words that may be in a video, also those the picture it starts from was made with.
    public static func allows(_ words: String) -> Bool {
        CompanionPhoto.allows(words) && !has(moving, words) && !has(elsewhere, words)
    }

    /// There's somebody in it.
    public static func hasSomeone(_ words: String) -> Bool { has(someone, words) }

    private static func has(_ pattern: String, _ words: String) -> Bool { words.range(of: pattern, options: .regularExpression) != nil }
}
