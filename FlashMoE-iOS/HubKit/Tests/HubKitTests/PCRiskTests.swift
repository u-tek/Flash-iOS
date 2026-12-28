import XCTest
@testable import HubKit

/// Which steps on the PC's screen ask. pc/screen_test.go reads the same list out of this file and
/// runs it through the PC's own rules: both have to say the same.
final class PCRiskTests: XCTestCase {
    static let steps = #"""
    [
    {"note":"a tab in a known program","act":{"do":"click","x":0.5,"y":0.5},"spot":{"app":"notepad","title":"Notes","name":"View","kind":"menuitem","known":true},"known":true,"needs":[]},
    {"note":"the same, the first time","act":{"do":"click"},"spot":{"app":"notepad","name":"View","kind":"menuitem","known":true},"needs":["new"]},
    {"note":"a program without a name","act":{"do":"click"},"spot":{"name":"View","kind":"menuitem","known":true},"known":true,"needs":["new"]},
    {"note":"scrolling in a known program","act":{"do":"scroll","by":5},"spot":{"app":"chrome","title":"Delete everything","kind":"document"},"known":true,"needs":[]},
    {"note":"scrolling in a new one","act":{"do":"scroll","by":5},"spot":{"app":"chrome","kind":"document","known":true},"needs":["new"]},

    {"note":"send","act":{"do":"click"},"spot":{"app":"outlook","title":"Hello","name":"Send","kind":"button","known":true},"known":true,"needs":["send"],"byhand":["send"]},
    {"note":"send, in German","act":{"do":"click"},"spot":{"app":"outlook","name":"Senden (Strg+Eingabe)","kind":"button","known":true},"known":true,"needs":["send"],"byhand":["send"]},
    {"note":"an arrow that only its insides call send","act":{"do":"click"},"spot":{"app":"whatsapp","id":"btnSendMessage","kind":"button","known":true},"known":true,"needs":["send"],"byhand":["send"]},
    {"note":"a word that only looks like it","act":{"do":"click"},"spot":{"app":"chrome","name":"Sendai weather","kind":"link","known":true},"known":true,"needs":[]},
    {"note":"the word send on a button","act":{"do":"click"},"spot":{"app":"chrome","name":"Send","kind":"text","known":true},"known":true,"needs":["send"],"byhand":["send"]},
    {"note":"a long headline with a risky word","act":{"do":"click"},"spot":{"app":"chrome","name":"Ten reasons people buy too much and how to stop it today","kind":"link","known":true},"known":true,"needs":[]},
    {"note":"a long name with a telling id","act":{"do":"click"},"spot":{"app":"chrome","name":"All of this in one go for the best price of the year today","id":"buy-now","kind":"link","known":true},"known":true,"needs":["buy"],"byhand":["buy"]},
    {"note":"a long name that starts with what it does","act":{"do":"click"},"spot":{"app":"chrome","name":"Buy now with one click: headphones, black, over the ear, 299 euros","kind":"link","known":true},"known":true,"needs":["buy"],"byhand":["buy"]},
    {"note":"enter in a chat","act":{"do":"key","keys":"enter"},"spot":{"app":"slack","name":"Message Sam","kind":"edit","known":true},"known":true,"needs":["send"]},
    {"note":"ctrl and enter","act":{"do":"key","keys":"ctrl+enter"},"spot":{"app":"outlook","kind":"document","known":true},"known":true,"needs":["send"]},
    {"note":"text with a line break sends too","act":{"do":"type","text":"hi\nthere"},"spot":{"app":"slack","name":"Message Sam","kind":"edit","known":true},"known":true,"needs":["send"]},

    {"note":"buy","act":{"do":"click"},"spot":{"app":"chrome","name":"Buy now","kind":"button","known":true},"known":true,"needs":["buy"],"byhand":["buy"]},
    {"note":"the basket","act":{"do":"click"},"spot":{"app":"msedge","name":"In den Warenkorb","kind":"button","known":true},"known":true,"needs":["buy"],"byhand":["buy"]},
    {"note":"a card number","act":{"do":"type","text":"4111"},"spot":{"app":"chrome","name":"Card number","kind":"edit","known":true},"known":true,"needs":["buy"]},

    {"note":"delete","act":{"do":"click"},"spot":{"app":"explorer","name":"Delete","kind":"button","known":true},"known":true,"needs":["delete"],"byhand":["delete"]},
    {"note":"don't save","act":{"do":"click"},"spot":{"app":"winword","name":"Don't Save","kind":"button","known":true},"known":true,"needs":["delete","confirm"],"byhand":["delete"]},
    {"note":"the delete key","act":{"do":"key","keys":"delete"},"spot":{"app":"explorer","name":"report.docx","kind":"item","known":true},"known":true,"needs":["delete"]},
    {"note":"shift and delete","act":{"do":"key","keys":"shift+delete"},"spot":{"app":"explorer","name":"report.docx","kind":"item","known":true},"known":true,"needs":["delete"]},
    {"note":"backspace in a text","act":{"do":"key","keys":"backspace"},"spot":{"app":"notepad","kind":"document","known":true},"known":true,"needs":[]},
    {"note":"backspace on a file","act":{"do":"key","keys":"backspace"},"spot":{"app":"explorer","name":"report.docx","kind":"item","known":true},"known":true,"needs":["unsure"]},
    {"note":"closing the window","act":{"do":"key","keys":"alt+f4"},"spot":{"app":"notepad","kind":"document","known":true},"known":true,"needs":["delete"]},
    {"note":"dragged to the bin","act":{"do":"drag","x2":0.9,"y2":0.9},"spot":{"app":"explorer","name":"report.docx","kind":"item","known":true},"to":{"app":"explorer","name":"Recycle Bin","kind":"item","known":true},"known":true,"needs":["delete","move"],"byhand":["delete"]},
    {"note":"a file dragged elsewhere","act":{"do":"drag"},"spot":{"app":"explorer","name":"report.docx","kind":"item","known":true},"to":{"app":"explorer","name":"Documents","kind":"item","known":true},"known":true,"needs":["move"]},
    {"note":"text marked with the mouse","act":{"do":"drag"},"spot":{"app":"winword","kind":"document","known":true},"to":{"app":"winword","kind":"document","known":true},"known":true,"needs":[]},

    {"note":"install","act":{"do":"click"},"spot":{"app":"chrome","name":"Install","kind":"button","known":true},"known":true,"needs":["install"],"byhand":["install"]},
    {"note":"anything in an installer","act":{"do":"click"},"spot":{"app":"vlc-setup","name":"Next","kind":"button","known":true},"known":true,"needs":["install"],"byhand":["install"]},
    {"note":"a program among the downloads","act":{"do":"click"},"spot":{"app":"chrome","name":"invoice.exe","kind":"button","known":true},"known":true,"needs":["install"],"byhand":["install"]},
    {"note":"cookies","act":{"do":"click"},"spot":{"app":"chrome","name":"Accept all","kind":"button","known":true},"known":true,"needs":["install"],"byhand":["install"]},
    {"note":"a file opened with two clicks","act":{"do":"double"},"spot":{"app":"explorer","name":"report.docx","kind":"item","known":true},"known":true,"needs":["open"]},
    {"note":"a word marked with two clicks","act":{"do":"double"},"spot":{"app":"winword","kind":"document","known":true},"known":true,"needs":[]},

    {"note":"sign in","act":{"do":"click"},"spot":{"app":"chrome","name":"Sign in","kind":"button","known":true},"known":true,"needs":["signin"]},
    {"note":"a password","act":{"do":"type","text":"x"},"spot":{"app":"chrome","name":"Password","kind":"edit","password":true,"known":true},"known":true,"needs":["password","signin"]},
    {"note":"a password without a name","act":{"do":"type","text":"x"},"spot":{"app":"chrome","kind":"edit","password":true,"known":true},"known":true,"needs":["password"]},
    {"note":"a key in a password","act":{"do":"key","keys":"ctrl+v"},"spot":{"app":"chrome","kind":"edit","password":true,"known":true},"known":true,"needs":["password"]},
    {"note":"a password manager","act":{"do":"click"},"spot":{"app":"KeePass","name":"Entry","kind":"item","known":true},"known":true,"needs":["signin"]},

    {"note":"the settings of Windows","act":{"do":"click"},"spot":{"app":"systemsettings","title":"Settings","name":"Bluetooth","kind":"item","known":true},"known":true,"needs":["settings"]},
    {"note":"a settings window","act":{"do":"click"},"spot":{"app":"chrome","title":"Settings - Google Chrome","name":"Home button","kind":"button","known":true},"known":true,"needs":["settings"]},
    {"note":"this app's own page","act":{"do":"click"},"spot":{"app":"msedge","title":"Flash-MoE - Edge","name":"Keep this computer awake","kind":"check","known":true},"known":true,"needs":["settings"]},

    {"note":"a terminal, whatever it is","act":{"do":"type","text":"dir"},"spot":{"app":"WindowsTerminal","kind":"document","known":true},"known":true,"needs":["terminal"]},
    {"note":"the run box","act":{"do":"key","keys":"win+r"},"spot":{"app":"explorer","name":"Desktop","kind":"item","known":true},"known":true,"needs":["terminal"]},
    {"note":"PowerShell in the start menu","act":{"do":"click"},"spot":{"app":"searchhost","name":"Windows PowerShell","kind":"item","known":true},"known":true,"needs":["terminal"]},

    {"note":"a yes in a window","act":{"do":"click"},"spot":{"app":"explorer","name":"Yes","kind":"button","known":true},"known":true,"needs":["confirm"]},
    {"note":"save","act":{"do":"click"},"spot":{"app":"winword","name":"Save","kind":"button","known":true},"known":true,"needs":["confirm"]},
    {"note":"another shortcut","act":{"do":"key","keys":"ctrl+s"},"spot":{"app":"winword","kind":"document","known":true},"known":true,"needs":["keys"]},
    {"note":"copying","act":{"do":"key","keys":"ctrl+c"},"spot":{"app":"winword","kind":"document","known":true},"known":true,"needs":[]},

    {"note":"an address opened","act":{"do":"key","keys":"enter"},"spot":{"app":"chrome","name":"Address and search bar","kind":"edit","known":true},"known":true,"needs":["open"]},
    {"note":"a search on a page","act":{"do":"key","keys":"enter"},"spot":{"app":"chrome","name":"Search","kind":"edit","known":true},"known":true,"needs":[]},
    {"note":"typing into a search","act":{"do":"type","text":"flowers"},"spot":{"app":"chrome","name":"Search","kind":"edit","known":true},"known":true,"needs":[]},
    {"note":"a whole letter typed on a page","act":{"do":"type","text":"Dear Sam, your new address is in the attachment. The door code is the same as before, and the parcel will be there on Tuesday morning."},"spot":{"app":"chrome","name":"Search","kind":"edit","known":true},"known":true,"needs":["send"]},
    {"note":"the same in a text","act":{"do":"type","text":"Dear Sam, your new address is in the attachment. The door code is the same as before, and the parcel will be there on Tuesday morning."},"spot":{"app":"winword","kind":"document","known":true},"known":true,"needs":[]},
    {"note":"typing where nothing is written","act":{"do":"type","text":"y"},"spot":{"app":"chrome","title":"Mail","kind":"document","known":true},"known":true,"needs":["unsure"]},

    {"note":"a page that doesn't say what's there","act":{"do":"click"},"spot":{"app":"chrome","title":"Mail","name":"Mail","kind":"document","known":true},"known":true,"needs":["unsure"]},
    {"note":"a button without a name","act":{"do":"click"},"spot":{"app":"spotify","kind":"button","known":true},"known":true,"needs":["unsure"]},
    {"note":"it couldn't be looked at","act":{"do":"click"},"spot":{"app":"game","name":"Play","kind":"button"},"known":true,"needs":["unsure"]},
    {"note":"the model isn't sure","act":{"do":"click","unsure":true},"spot":{"app":"notepad","name":"View","kind":"menuitem","known":true},"known":true,"needs":["unsure"]},
    {"note":"the model says what it is","act":{"do":"click","says":"The blue arrow that sends the mail: Send"},"spot":{"app":"mailer","name":"Arrow","kind":"button","known":true},"known":true,"needs":["send"],"byhand":["send"]},
    {"note":"a menu of the right button","act":{"do":"right"},"spot":{"app":"explorer","name":"Delete me.txt","kind":"item","known":true},"known":true,"needs":[]}
    ]
    """#

    private struct Step: Decodable {
        var note: String, act: PCAct, spot: PCSpot, to: PCSpot?, known: Bool?, needs: [PCRisk.Need], byhand: [PCRisk.Need]?
    }

    func testWhatAsks() throws {
        let all = try JSONDecoder().decode([Step].self, from: Data(Self.steps.utf8))
        XCTAssertGreaterThan(all.count, 50)
        for s in all {
            let got = PCRisk.needs(s.act, at: s.spot, to: s.to ?? PCSpot(), known: s.known ?? false)
            XCTAssertEqual(Set(got), Set(s.needs), s.note)
            XCTAssertEqual(PCRisk.byHand(s.act, got), s.byhand ?? [], s.note)
        }
    }

    func testEitherIsEnoughToAsk() throws {
        XCTAssertEqual(PCRisk.both([.new], [.send, .new]), [.new, .send])
        // a reason this app doesn't know yet still asks
        XCTAssertEqual(try JSONDecoder().decode([PCRisk.Need].self, from: Data(#"["send","something new"]"#.utf8)), [.send, .unsure])
        XCTAssertEqual(Set(PCRisk.Need.allCases.map(\.word)).count, PCRisk.Need.allCases.count)
    }
}
