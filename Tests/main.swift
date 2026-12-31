import Foundation

func check(_ ok: Bool, _ what: String) {
    print(ok ? "ok   \(what)" : "FAIL \(what)")
    if !ok { exit(1) }
}

let json = """
{"version":1,"items":[
 {"name":"IMG_1.PNG","size":10,"type":"chat","importance":"unsure"},
 {"name":"IMG_1.PNG","size":20,"type":"meme_or_joke","importance":"not_needed"},
 {"name":"IMG_2.PNG","size":30,"type":"shopping","importance":"not_needed"},
 {"name":"IMG_2.PNG","size":30,"type":"document_or_form","importance":"important"}],
 "copied":[{"name":"IMG_1.PNG","size":10}]}
"""
let list = try JSONDecoder().decode(PhotoList.self, from: Data(json.utf8))
let m = Matcher(list.items)
check(m.match(name: "IMG_1.PNG", size: 20)?.importance == .notNeeded, "same name, right size")
check(m.match(name: "img_1.png", size: 10)?.importance == .unsure, "letter case does not matter")
check(m.match(name: "IMG_1.PNG", size: 11) == nil, "same name, other size is not a match")
check(m.match(name: "IMG_9.PNG", size: 10) == nil, "unknown name is not a match")
check(m.match(name: "IMG_1.PNG", size: 0) == nil, "unknown size is not a match")
check(m.match(name: "IMG_2.PNG", size: 30)?.importance == .important, "the careful label wins")
let shopping = list.items[2], meme = list.items[1]
check(Albums.names(for: shopping, kept: false) == ["Not needed"], "junk goes only to Not needed")
check(Albums.names(for: meme, kept: false) == ["Memes and jokes"] && !Albums.isJunk(meme), "memes get an album and are not junk")
check(Albums.names(for: list.items[2], kept: true) == ["Important", "Shopping"], "kept junk becomes Important")
check(Albums.names(for: list.items[0], kept: false) == ["Unsure", "Chats"], "unsure keeps its type album")
for type in ["people", "document_or_form", "receipt_or_payment"] {
    let item = ListItem(name: "A.JPG", size: 1, type: type, importance: .notNeeded)
    check(!Albums.isJunk(item) && !Albums.names(for: item, kept: false).contains("Not needed"), "\(type) is never junk")
}
let copies = Copies(list.copied)
check(copies.has(name: "img_1.png", size: 10), "a copied file is known")
check(!copies.has(name: "IMG_1.PNG", size: 20) && !copies.has(name: "IMG_1.PNG", size: 0), "another size is not a copy")
let old = try JSONDecoder().decode(ListItem.self, from: Data(#"{"name":"A.PNG","size":1,"type":"chat","importance":"unsure"}"#.utf8))
check(old.about == nil && old.secret == nil, "a list without descriptions still loads")
let new = try JSONDecoder().decode(ListItem.self, from: Data(#"{"name":"A.PNG","size":1,"type":"receipt_or_payment","importance":"important","about":"Café bill from Kraków","private":true}"#.utf8))
check(new.secret == true && new.about == "Café bill from Kraków", "description and private mark are read")
check(Albums.matches(new, "cafe BILL") && Albums.matches(new, "krakow receipt") && !Albums.matches(new, "cafe dog"), "search needs every word and ignores accents")
var plain = new
plain.secret = nil
check(Matcher.careful([plain, new])?.secret == true && Matcher.careful([plain, plain])?.secret == nil && Matcher.careful([]) == nil, "one private label makes it private")
check(["Shopping", "Not needed", "Chats", "Unsure", "Important"].sorted(by: Albums.order) == ["Important", "Unsure", "Not needed", "Chats", "Shopping"], "album order")
let edits = Copies([CopiedFile(name: "IMG_E0042.HEIC", size: 77)])
check(edits.hasEdit(of: "IMG_0042.PNG", size: 77) && edits.hasEdit(of: "img_0042.heic", size: 77), "an edited version is found")
check(!edits.hasEdit(of: "IMG_0042.PNG", size: 78) && !edits.hasEdit(of: "IMG_0043.PNG", size: 77) && !edits.hasEdit(of: "IMG_0042.PNG", size: 0), "another edit is not a match")
let near: (Int, Int) -> Bool = { $1 - $0 <= 1 }
check(Similar.groups([1, 2, 3, 7, 9, 10], close: near) == [[1, 2, 3], [9, 10]], "look-alikes are grouped, singles are not")
let within2: (Int, Int) -> Bool = { $1 - $0 <= 2 }
check(Similar.groups([1, 2, 3, 4, 5], toFirst: true, close: within2) == [[1, 2, 3], [4, 5]], "a slow change is split into groups")
check(Similar.groups([Int](), close: near).isEmpty, "no photos, no groups")
print("All checks passed")
