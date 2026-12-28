import XCTest
@testable import HubKit

final class PythonPackagesTests: XCTestCase {
    func testWhatCodeImports() {
        XCTAssertEqual(PythonCode.imports("import os, numpy as np\nfrom docx.shared import Pt\nimport a.b.c; import d  # import no\nprint('import x')"), ["os", "numpy", "docx", "a", "d"])
        XCTAssertEqual(PythonCode.imports("def f():\n    import qrcode\n    return qrcode"), ["qrcode"])
        XCTAssertEqual(PythonCode.imports("from . import x\nfrom .y import z\nimportant = 1\nimport"), [])
        XCTAssertEqual(PythonCode.imports("t = '''\nimport nothing\n'''\nimport real\n\"\"\"one line\"\"\"\nimport too"), ["real", "too"])
    }

    /// Code that has its own way out when a package is missing isn't a reason to ask.
    func testWhatItOnlyTries() {
        XCTAssertEqual(PythonCode.imports("try:\n    import cairosvg\n    import x\nexcept ImportError:\n    import tomli as t\nimport after"), ["after"])
        XCTAssertEqual(PythonCode.imports("for m in names:\n    try:\n        __import__(m)\n    except Exception: pass\n    import inner"), ["inner"])
        XCTAssertEqual(PythonCode.imports("with contextlib.suppress(ImportError):\n    import maybe\nimport sure"), ["sure"])
    }

    func testNames() {
        XCTAssertEqual(PythonCode.name("Python_Docx >=1.0"), "python-docx")
        XCTAssertEqual(PythonCode.name("pdfminer.six[image]"), "pdfminer-six")
        XCTAssertEqual(PythonCode.name("; rm -rf"), "")
        for m in ["json", "numpy", "PIL", "pillow", "cv2", "opencv-python", "sklearn", "scikit-learn", "yaml", "js", "_ctypes", "ssl", "matplotlib"] { XCTAssertTrue(PythonCode.isBuiltIn(m), m) }
        for m in ["pypdf", "docx", "qrcode", "svglib", "cairosvg", "reportlab"] { XCTAssertFalse(PythonCode.isBuiltIn(m), m) }
    }

    private func entry(_ name: String, _ imports: [String], needs: [String] = []) -> JSONValue {
        ["name": .string(name), "file_name": .string("https://files.pythonhosted.org/packages/ab/cd/\(name)-1.0-py3-none-any.whl"), "sha256": "00",
         "imports": .array(imports.map { .string($0) }), "depends": .array(needs.map { .string($0) })]
    }
    private var some: PythonPackages {
        var p = PythonPackages()
        p.add("openpyxl", ["version": "3.1.5", "packages": ["openpyxl": entry("openpyxl", ["openpyxl"], needs: ["et-xmlfile"]), "et-xmlfile": entry("et_xmlfile", ["et_xmlfile"])]], bytes: 10)
        p.add("python-docx", ["version": "1.2.0", "packages": ["python-docx": entry("python_docx", ["docx"], needs: ["lxml", "typing-extensions"]), "typing-extensions": entry("typing_extensions", ["typing_extensions"])]], bytes: 20)
        return p
    }

    func testWhatIsMissing() {
        let none = PythonPackages()
        XCTAssertEqual(none.missing(for: "import docx, numpy\nimport pypdf"), ["python-docx", "pypdf"])
        XCTAssertEqual(none.missing(for: "import docx", asked: ["python-docx"]), ["python-docx"])
        XCTAssertEqual(none.missing(for: "import bt", asked: ["beautiful-thing"]), ["beautiful-thing"])
        XCTAssertEqual(none.missing(for: "import bt, pypdf", asked: ["python_docx"]), ["python-docx", "bt", "pypdf"])
        XCTAssertEqual(none.missing(for: "import helpers", own: ["helpers"]), [])
        XCTAssertEqual(none.missing(for: "print(1)", asked: ["pillow", ""]), [])
        XCTAssertEqual(some.missing(for: "import docx, openpyxl, et_xmlfile", asked: ["Python-Docx"]), [])
        XCTAssertEqual(some.missing(for: "import docx, pypdf"), ["pypdf"])
    }

    func testTakingOneOut() {
        var p = some
        XCTAssertEqual(p.items.map(\.name), ["openpyxl", "python-docx"])
        XCTAssertEqual(p.files.count, 4)
        p.remove("openpyxl")
        XCTAssertEqual(Set(p.entries.keys), ["python-docx", "typing-extensions"])
        XCTAssertEqual(p.modules, ["docx", "typing_extensions"])
        p.remove("python-docx")
        XCTAssertTrue(p.entries.isEmpty)
    }

    /// The interpreter gets them from the app, never from the internet.
    func testTheListForPython() throws {
        let base: JSONValue = ["info": ["python": "3.12.7"], "packages": ["lxml": ["name": "lxml", "file_name": "lxml.whl"]]]
        let l = some.lock(base)
        XCTAssertEqual(l["packages"]?["python-docx"]?["file_name"]?.stringValue, "python://phone/wheel/python_docx-1.0-py3-none-any.whl")
        XCTAssertEqual(l["packages"]?["lxml"]?["file_name"]?.stringValue, "lxml.whl")
        XCTAssertEqual(l["info"]?["python"]?.stringValue, "3.12.7")
        XCTAssertFalse(l.jsonString.contains("pythonhosted"))
        XCTAssertEqual(try JSONDecoder().decode(PythonPackages.self, from: JSONEncoder().encode(some)).entries, some.entries)
    }

    func testWhereItMayGo() {
        XCTAssertEqual(PythonPage.outside("/pypi/pypi/pypdf/json")?.absoluteString, "https://pypi.org/pypi/pypdf/json")
        XCTAssertEqual(PythonPage.outside("/files/packages/22/9e/pypdf-7.whl")?.absoluteString, "https://files.pythonhosted.org/packages/22/9e/pypdf-7.whl")
        for p in ["/pypi/pypi/../x/json", "/files/other", "/pypi/simple/x", "/elsewhere", ""] { XCTAssertNil(PythonPage.outside(p), p) }
        XCTAssertEqual(PythonPage.wheel("https://files.pythonhosted.org/packages/a/b/x-1.0-py3-none-any.whl"), "x-1.0-py3-none-any.whl")
        for w in ["../../x.json", "x.whl/..", ".whl", "a b.whl"] { XCTAssertNil(PythonPage.wheel(w), w) }
        XCTAssertFalse(PythonPage.html().contains("pypi.org"))
        XCTAssertTrue(PythonPage.html().contains("connect-src python:\""))
    }
}
