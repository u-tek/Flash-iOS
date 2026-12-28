/*
 * PythonPackages.swift — packages from PyPI for the Python on the phone (Hub/Tools/PythonShelf.swift):
 * which ones a piece of code needs that aren't there, and what's kept of those that were installed.
 * Tried against the real Pyodide by tools/check/python.sh.
 */

import Foundation

/// What a piece of Python wants to import.
public enum PythonCode {
    /// The modules it can't do without, in order. One it only tries for (in `try`, or with the
    /// error suppressed) isn't among them: the code has a way of its own when it's missing.
    public static func imports(_ code: String) -> [String] {
        var out: [String] = []
        var guarded: Int?
        var quote: String?
        for raw in code.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw)
            // the inside of a text over several lines isn't code
            if let q = quote {
                guard let end = line.range(of: q) else { continue }
                line = String(line[end.upperBound...])
                quote = nil
            }
            for q in ["\"\"\"", "'''"] where !(line.components(separatedBy: q).count - 1).isMultiple(of: 2) {
                quote = q
                if let from = line.range(of: q, options: .backwards) { line = String(line[..<from.lowerBound]) }
                break
            }
            let bare = line.drop { $0 == " " || $0 == "\t" }
            guard !bare.isEmpty, !bare.hasPrefix("#") else { continue }
            let depth = line.count - bare.count
            if let g = guarded {
                if depth > g { continue }
                guarded = nil
            }
            if bare.hasPrefix("try:") || bare.hasPrefix("except") || (bare.hasPrefix("with ") && bare.contains("suppress(")) { guarded = depth; continue }
            for part in bare.split(separator: ";") {
                let words = part.split(whereSeparator: \.isWhitespace).map(String.init)
                if words.count > 2, words[0] == "from", words[2].hasPrefix("import") { add(words[1], to: &out) }
                if words.count > 1, words[0] == "import" {
                    let all = part.drop(while: \.isWhitespace).dropFirst(6).prefix { $0 != "#" }
                    for m in all.split(separator: ",") {
                        if let f = m.split(whereSeparator: \.isWhitespace).first { add(String(f), to: &out) }
                    }
                }
            }
        }
        return out
    }

    private static func add(_ dotted: String, to out: inout [String]) {
        let top = String(dotted.prefix { $0 != "." })
        guard let f = top.first, f == "_" || f.isLetter, top.allSatisfy({ $0 == "_" || $0.isLetter || $0.isNumber }), !out.contains(top) else { return }
        out.append(top)
    }

    /// Part of Python, or it comes by itself with the first import. Modules and packages by name.
    public static func isBuiltIn(_ name: String) -> Bool { name.hasPrefix("_") || own.contains(name) }

    /// The package a module is in, where it has another name.
    public static func package(for module: String) -> String { otherNames[module] ?? name(module) }

    /// A package's name the way PyPI compares them, without a version or extras; empty when it can't be one.
    public static func name(_ s: String) -> String {
        var out = ""
        for c in s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if c == "-" || c == "_" || c == "." { if !out.hasSuffix("-") { out.append("-") } }
            else if c.isASCII, c.isLetter || c.isNumber { out.append(c) }
            else { break }
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private static let otherNames: [String: String] = [
        "docx": "python-docx", "pptx": "python-pptx", "dotenv": "python-dotenv", "fitz": "pymupdf", "jwt": "pyjwt", "slugify": "python-slugify",
        "barcode": "python-barcode", "fpdf": "fpdf2", "pdfminer": "pdfminer-six", "speech_recognition": "speechrecognition", "serial": "pyserial",
        "OpenSSL": "pyopenssl", "jose": "python-jose", "telegram": "python-telegram-bot", "discord": "discord-py", "github": "pygithub",
        "usb": "pyusb", "gi": "pygobject", "MySQLdb": "mysqlclient", "psycopg2": "psycopg2-binary",
    ]

    /// Python 3.12's modules, and the packages Pyodide 0.27.7 brings, by their modules and their names.
    private static let own = Set("""
        Bio BioSQL CoolProp Crypto IPython PIL RobotRaconteur abc affine aifc aiohttp aiosignal altair annotated-types annotated_types antigravity anyio apsw argon2 argon2-cffi argon2-cffi-bindings
        argparse array arro3 arro3-compute arro3-core arro3-io asciitree ast astropy astropy-iers-data astropy_iers_data asttokens async-timeout async_timeout asyncio atexit atomicwrites attr attrs
        audioop autograd awkward-cpp awkward_cpp b2d base64 bcrypt bdb beautifulsoup4 bigtests binascii biopython bisect bitarray bitstring bleach bokeh boost-histogram boost_histogram brotli bs4
        buffer-test builtins bz2 cProfile cachetools calendar cartopy casadi cbor-diag cbor_diag certifi cffi cffi-example cffi_example cftime cgi cgitb charset-normalizer charset_normalizer chunk
        clarabel click cligj clingo cloudpickle cmath cmd cmyt code codecs codeop collections colorspacious colorsys compileall concurrent configparser contextlib contextvars contourpy coolprop copy
        copyreg coverage cpp-exceptions-test cpp-exceptions-test2 cramjam crc32c crypt cryptography css-inline css_inline cssselect csv ctypes curses cv2 cvxpy cvxpy-base cycler cysignals cytoolz
        dataclasses datetime dateutil dbm decimal decorator demes deprecation difflib dis distlib distro doctest docutils duckdb email encodings ensurepip enum erfa errno ewah-bool-utils
        ewah_bool_utils exceptiongroup executing fastparquet faulthandler fcntl filecmp fileinput fiona flint fnmatch fontTools fonttools fpcast-test fractions freesasa frozenlist fsspec ftplib
        functools future galpy gc gdal genericpath gensim geopandas geos getopt getpass gettext glob gmpy2 google graphlib grp gsw gzip h11 h3 h5py hashlib heapq hmac html html5lib http httpcore
        httpx idlelib idna igraph imageio imaplib imghdr iminuit importlib iniconfig inspect io ipaddress ipython isympy itertools jedi jinja2 jiter joblib js json jsonschema jsonschema-
        specifications jsonschema_specifications keyword kiwisolver lakers lakers-python lazy-loader lazy-object-proxy lazy_loader lazy_object_proxy lib2to3 libcst libhdf5 libheif libmagic lightgbm
        linecache locale logbook logging lxml lzma magic mailbox mailcap markupsafe marshal math matplotlib matplotlib-inline matplotlib-pyodide matplotlib_pyodide memory-allocator memory_allocator
        micropip mimetypes mmap mmh3 mne modulefinder more-itertools more_itertools mpl_toolkits mpmath msgpack msgspec msilib msprime msvcrt multidict multiprocessing munch mypy mypyc nacl narwhals
        netCDF4 netcdf4 netrc networkx newick nh3 nis nlopt nltk nntplib nt ntpath nturl2path numbers numcodecs numpy opcode openai openblas opencv-python openssl operator optlang optparse orjson os
        osqp ossaudiodev packaging pandas parso pathlib patsy pcodec pdb peewee pi-heif pi_heif pickle pickletools pillow pillow-heif pillow_heif pip pipes pkg_resources pkgconfig pkgutil platform
        plistlib pluggy polars poplib posix posixpath ppl pplpy pprint primecountpy profile prompt-toolkit prompt_toolkit protobuf pstats pty pure-eval pure_eval pwd py py_compile pyarrow pyclbr
        pyclipper pycparser pycryptodome pydantic pydantic-core pydantic_core pydecimal pydoc pydoc-data pydoc_data pyerfa pyexpat pygame pygame-ce pygments pyheif pyiceberg pyinstrument pylab
        pynacl pyodide pyodide-http pyodide-unix-timezones pyodide_http pyodide_js pyparsing pyproj pyrsistent pysam pysat pyshp pytest pytest-asyncio pytest-benchmark pytest-httpx python-dateutil
        python-flint python-magic python-sat python-solvespace python_solvespace pytz pywavelets pywt pyxel pyxirr pyyaml queue quopri random rasterio rateslib re readline rebound reboundx
        referencing regex reprlib requests resource retrying rich river rlcompleter robotraconteur rpds rpds-py ruamel ruamel-yaml runpy rust-abi-test rust-panic-test sched scikit-image scikit-learn
        scipy screed secrets select selectors setuptools shapefile shapely sharedlib-test sharedlib-test-py shelve shlex shutil signal simplejson sisl sisl_toolbox site six skimage sklearn smart-
        open smart_open smtplib sndhdr sniffio socket socketserver sortedcontainers soupsieve sourmash soxr sparseqr spwd sqlalchemy sqlite3 sre_compile sre_constants sre_parse ssl stack-data
        stack_data stat statistics statsmodels strictyaml string stringprep struct subprocess suitesparse sunau svgwrite swiglpk sympy symtable sys sysconfig syslog tabnanny tarfile tblib telnetlib
        tempfile termcolor termios test texttable textwrap this threading threadpoolctl tiktoken tiktoken_ext time timeit tkinter tlz token tokenize tomli tomli-w tomli_w tomllib toolz tqdm trace
        traceback tracemalloc traitlets traits tree-sitter tree-sitter-go tree-sitter-java tree-sitter-python tree_sitter tree_sitter_go tree_sitter_java tree_sitter_python tskit tty turtle
        turtledemo types typing typing-extensions typing_extensions tzdata uncertainties unicodedata unittest unix_timezones unyt urllib urllib3 uu uuid vega-datasets vega_datasets venv warnings
        wave wcwidth weakref webbrowser webencodings wheel winreg winsound wordcloud wrapt wsgiref xarray xdrlib xgboost xlrd xml xmlrpc xxhash xyzservices yaml yarl yt zarr zengl zfpy zipapp
        zipfile zipimport zlib zoneinfo zstandard
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}

/// The packages that were installed, and what the interpreter has to know about them.
public struct PythonPackages: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var name: String
        public var version: String
        public var bytes: Int
        public var added: Date
        public var id: String { name }
    }
    /// Those the user said yes to, by name.
    public private(set) var items: [Item] = []
    /// They and what they need: entries of Pyodide's lock file, by its names.
    public private(set) var entries: [String: JSONValue] = [:]

    public init() {}

    /// The modules they bring.
    public var modules: Set<String> {
        var out = Set<String>()
        for e in entries.values {
            for m in e["imports"]?.arrayValue ?? [] { if let s = m.stringValue { out.insert(String(s.prefix { $0 != "." })) } }
        }
        return out
    }
    /// Their files.
    public var files: Set<String> { Set(entries.values.compactMap(Self.file)) }
    private static func file(_ e: JSONValue) -> String? { e["file_name"]?.stringValue.flatMap(PythonPage.wheel) }

    /// The packages code needs that aren't there. `asked`: those the model named itself. `own`:
    /// modules that are files of the user's.
    public func missing(for code: String, asked: [String] = [], own: Set<String> = []) -> [String] {
        let brought = modules, here = Set(entries.keys.map(PythonCode.name)).union(items.map(\.name))
        var out = asked.map(PythonCode.name).filter { !$0.isEmpty && !PythonCode.isBuiltIn($0) && !here.contains($0) }
        let open = PythonCode.imports(code).filter { !PythonCode.isBuiltIn($0) && !brought.contains($0) && !own.contains($0) }
        // a module the model named the package of is found there: `import bt`, "beautiful-thing"
        if open.count > out.count { out += open.map(PythonCode.package).filter { !here.contains($0) } }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// One more: what the installer says about it (`PythonPage.installer`).
    public mutating func add(_ name: String, _ found: JSONValue, bytes: Int, at now: Date = Date()) {
        for (k, e) in found["packages"]?.objectValue ?? [:] { entries[k] = e }
        items.removeAll { $0.name == name }
        items.append(Item(name: name, version: found["version"]?.stringValue ?? "", bytes: bytes, added: now))
        items.sort { $0.name < $1.name }
    }

    /// Without this one, and without what only it needed.
    public mutating func remove(_ name: String) {
        items.removeAll { $0.name == name }
        let byName = Dictionary(entries.keys.map { (PythonCode.name($0), $0) }, uniquingKeysWith: { a, _ in a })
        var keep = Set<String>(), open = items.map(\.name)
        while let n = open.popLast() {
            guard let k = byName[PythonCode.name(n)], keep.insert(k).inserted else { continue }
            open += (entries[k]?["depends"]?.arrayValue ?? []).compactMap(\.stringValue)
        }
        entries = entries.filter { keep.contains($0.key) }
    }

    /// Pyodide's own lock file with these in it.
    public func lock(_ base: JSONValue) -> JSONValue {
        guard case .object(var all) = base, case .object(var packages)? = all["packages"] else { return base }
        for (k, e) in entries {
            guard case .object(var entry) = e, let f = Self.file(e) else { continue }
            entry["file_name"] = .string(PythonPage.root + "wheel/" + f)
            packages[k] = .object(entry)
        }
        all["packages"] = .object(packages)
        return .object(all)
    }
}
