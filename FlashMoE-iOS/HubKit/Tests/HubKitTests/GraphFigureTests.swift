import XCTest
@testable import HubKit

final class GraphFigureTests: XCTestCase {
    private func ys(_ g: GraphFigure?) -> [[Double]] { g?.series.map { $0.dots.map(\.y) } ?? [] }

    func testAsItsAskedFor() throws {
        let g = try XCTUnwrap(GraphFigure(#"{"kind":"line","title":"Rain","labels":["Mon","Tue","Wed"],"series":[{"name":"Berlin","values":[3,5,0]},{"name":"Rome","values":[1,0,2.5]}],"unit":"mm"}"#))
        XCTAssertEqual(g.kind, .line); XCTAssertEqual(g.title, "Rain"); XCTAssertEqual(g.unit, "mm")
        XCTAssertEqual(g.labels, ["Mon", "Tue", "Wed"])
        XCTAssertEqual(g.series.map(\.name), ["Berlin", "Rome"])
        XCTAssertEqual(ys(g), [[3, 5, 0], [1, 0, 2.5]])
        XCTAssertEqual(g.series[0].dots[1], .init(x: 1, label: "Tue", y: 5))
        XCTAssertEqual(g.span, 0...5)
        let at = try XCTUnwrap(g.nearest(1.3))
        XCTAssertEqual(at.dot.label, "Tue"); XCTAssertEqual(at.all.map(\.y), [5, 0])
        XCTAssertEqual(g.spoken, "Berlin: Mon 3 mm, Tue 5 mm, Wed 0 mm. Rome: Mon 1 mm, Tue 0 mm, Wed 2.5 mm")
    }

    /// The ways small models write the same three bars.
    func testOneSeriesManyWays() {
        for t in [
            #"{"kind":"bars","labels":["A","B","C"],"values":[1,2,3]}"#,
            #"{"type":"bar","labels":["A","B","C"],"series":[1,2,3]}"#,
            #"{"type":"bar","labels":["A","B","C"],"series":[[1,2,3]]}"#,
            #"{"type":"bar chart","data":[{"label":"A","value":1},{"label":"B","value":2},{"label":"C","value":3}]}"#,
            #"{"chart":"bars","bars":[{"name":"A","value":"1"},{"name":"B","value":"2"},{"name":"C","value":"3"}]}"#,
            #"{"type":"column","series":[{"data":[["A",1],["B",2],["C",3]]}]}"#,
            #"{"type":"bar","data":{"labels":["A","B","C"],"datasets":[{"label":"","data":[1,2,3]}]},"options":{"responsive":true}}"#,
            #"{"kind":"bars","data":{"A":1,"B":2,"C":3}}"#,
            #"{"kind":"bars","x":["A","B","C"],"y":[1,2,3]}"#,
            #"{"kind":"bars","xAxis":{"data":["A","B","C"]},"series":[{"data":[1,2,3]}]}"#,
            "{kind: 'bars', labels: ['A', 'B', 'C',], values: [1, 2, 3,],}",
            "Here it is:\n{\n  \"kind\": \"bars\", // a chart\n  “labels”: [“A”, “B”, “C”],\n  \"values\": [1, 2, 3]\n}\nHope it helps",
            #"{"kind":"bars","labels":["A","B","C"],"values":[1,2,3"#,
        ] {
            let g = GraphFigure(t)
            XCTAssertEqual(g?.kind, .bars, t)
            XCTAssertEqual(ys(g), [[1, 2, 3]], t)
            XCTAssertEqual(g?.series.first?.dots.map(\.label), ["A", "B", "C"], t)
        }
    }

    func testMoreSeries() {
        for t in [
            #"{"kind":"line","labels":["Jan","Feb"],"series":{"Berlin":[1,2],"Rome":[3,4]}}"#,
            #"{"kind":"line","data":[{"month":"Jan","Berlin":1,"Rome":3},{"month":"Feb","Berlin":2,"Rome":4}]}"#,
            #"{"kind":"line","labels":["Jan","Feb"],"series":[[1,2],[3,4]],"names":["Berlin","Rome"]}"#,
            #"{"type":"line","data":{"labels":["Jan","Feb"],"datasets":[{"label":"Berlin","data":[1,2]},{"label":"Rome","data":[3,4]}]}}"#,
        ] {
            let g = GraphFigure(t)
            XCTAssertEqual(ys(g), [[1, 2], [3, 4]], t)
            XCTAssertEqual(g?.series.map(\.name), ["Berlin", "Rome"], t)
            XCTAssertEqual(g?.labels, ["Jan", "Feb"], t)
        }
    }

    func testNumbersAlongTheBottom() {
        let p = GraphFigure(#"{"kind":"scatter","series":[{"name":"Cars","points":[{"x":1200,"y":30},{"x":900,"y":42.5}]},{"name":"Vans","points":[[2000,18]]}],"xLabel":"kg"}"#)
        XCTAssertEqual(p?.kind, .points); XCTAssertEqual(p?.along, "kg"); XCTAssertEqual(p?.labels, [])
        XCTAssertEqual(p?.series.first?.dots.map(\.x), [1200, 900])
        XCTAssertEqual(p?.series.last?.dots.map(\.x), [2000])
        XCTAssertEqual(GraphFigure(#"{"kind":"points","data":[[1,2],[3,4],[5,1]]}"#)?.series.first?.dots.map(\.x), [1, 3, 5])
        // years at different distances stand where they belong, ones in step keep their names
        XCTAssertEqual(GraphFigure(#"{"kind":"line","labels":[2000,2010,2015],"values":[1,2,3]}"#)?.series.first?.dots.map(\.x), [2000, 2010, 2015])
        XCTAssertEqual(GraphFigure(#"{"kind":"line","labels":["2000","2010","2020"],"values":[1,2,3]}"#)?.labels, ["2000", "2010", "2020"])
        XCTAssertEqual(GraphFigure(#"{"kind":"line","x":[1,2,5],"y":[1,2,3]}"#)?.series.first?.dots.map(\.x), [1, 2, 5])
    }

    func testAmountsWithUnits() {
        let g = GraphFigure(#"{"kind":"pie","data":[{"label":"Rent","value":"$1,250"},{"label":"Food","value":"$400.50"},{"label":"Fun","value":"$0"}]}"#)
        XCTAssertEqual(g?.kind, .parts); XCTAssertEqual(g?.unit, "$")
        XCTAssertEqual(g?.parts.map(\.name), ["Rent", "Food"])
        XCTAssertEqual(g?.parts.first?.share ?? 0, 0.757, accuracy: 0.001)
        XCTAssertEqual(g?.spoken, "Rent: 76%, Food: 24%")
        XCTAssertEqual(GraphFigure(#"{"kind":"bars","labels":["A","B"],"values":["12%","30 %"]}"#)?.unit, "%")
    }

    func testGapsAndTooMany() throws {
        let g = try XCTUnwrap(GraphFigure(#"{"kind":"line","labels":["a","b","c"],"values":[1,null,3]}"#))
        XCTAssertEqual(g.series[0].dots.map(\.x), [0, 2])
        XCTAssertEqual(GraphFigure(#"{"kind":"line","labels":["a","b","c"],"values":[1,NaN,3]}"#)?.series.first?.dots.count, 2)
        let nine = GraphFigure("{\"kind\":\"parts\",\"labels\":[" + (1...9).map { "\"P\($0)\"" }.joined(separator: ",") + "],\"values\":[9,8,7,6,5,4,3,2,1]}")
        XCTAssertEqual(nine?.parts.count, 6)
        XCTAssertEqual(nine?.parts.last?.name, "Other"); XCTAssertEqual(nine?.parts.last?.value, 10)
        let many = GraphFigure("{\"kind\":\"line\",\"labels\":[1,2],\"series\":[" + (1...9).map { "{\"name\":\"S\($0)\",\"values\":[1,2]}" }.joined(separator: ",") + "]}")
        XCTAssertEqual(many?.series.count, 6)
    }

    func testWhatIsNone() {
        for t in ["", "{}", "[]", "[1,2,3]", #"{"kind":"line"}"#, #"{"kind":"line","values":[]}"#, #"{"kind":"line","values":["a","b"]}"#, #"{"kind":"line","labels":["a"],"values":[1]}"#,
                  #"{"title":"Paint","items":[{"slider":"width","min":1,"max":20}]}"#, #"{"kind":"pie","values":[0,0]}"#, #"{"kind":"pie","labels":["a","b"],"values":[-1,2]}"#, "x = 3"] {
            XCTAssertNil(GraphFigure(t), t)
        }
    }

    func testHowItsDrawn() {
        func scale(_ kind: String, _ v: String) -> ClosedRange<Double>? { GraphFigure("{\"kind\":\"\(kind)\",\"values\":[\(v)]}")?.scale }
        XCTAssertEqual(scale("line", "3,5,0"), 0...5)
        XCTAssertEqual(scale("bars", "101,102"), 0...102)
        XCTAssertEqual(scale("line", "-2,4"), -2...4)
        XCTAssertEqual(scale("line", "100,110")!.lowerBound, 98.5, accuracy: 0.001)
        XCTAssertGreaterThan(scale("line", "7,7")!.upperBound, 7)
        let year = GraphFigure("{\"kind\":\"line\",\"labels\":[" + (1...12).map { "\"M\($0)\"" }.joined(separator: ",") + "],\"values\":[1,2,3,4,5,6,7,8,9,10,11,12]}")
        XCTAssertEqual(year?.marks().map(\.label), ["M1", "M4", "M7", "M9", "M12"])
        XCTAssertEqual(year?.marks().map(\.x), [0, 3, 6, 8, 11])
        XCTAssertEqual(GraphFigure(#"{"kind":"line","labels":["a","b"],"values":[1,2]}"#)?.marks().count, 2)
        let bars = GraphFigure(#"{"kind":"bars","labels":["Rent","Food"],"values":[900,450],"unit":"€"}"#)?.rows
        XCTAssertEqual(bars?.bars.map(\.label), ["€900", "€450"]); XCTAssertEqual(bars?.bars.map(\.share), [1, 0.5])
        XCTAssertNil(GraphFigure(#"{"kind":"bars","values":[-1,2]}"#)?.rows)
    }

    func testKindWithoutASay() {
        XCTAssertEqual(GraphFigure(#"{"labels":["a","b"],"values":[1,2]}"#)?.kind, .bars)
        XCTAssertEqual(GraphFigure(#"{"values":[1,2,3,4,5,6,7,8,9,10]}"#)?.kind, .line)
        XCTAssertEqual(GraphFigure(#"{"type":"lineChart","labels":["a","b"],"values":[1,2]}"#)?.kind, .line)
    }

    // MARK: in a touch card

    func testInACard() throws {
        let alone = try XCTUnwrap(TouchCard(#"{"kind":"area","title":"Visitors","labels":["Mon","Tue"],"values":[10,20]}"#))
        guard case .graph(let g)? = alone.pieces.first else { return XCTFail("\(alone.pieces)") }
        XCTAssertEqual(g.kind, .area)
        let card = try XCTUnwrap(TouchCard(#"{"title":"Trip","items":[{"slider":"days","min":1,"max":9},{"chart":"line","label":"Cost","labels":["a","b"],"series":[{"name":"x","values":[1,2]}]},{"kind":"pie","values":[1,2],"labels":["a","b"]}]}"#))
        XCTAssertEqual(card.pieces.count, 3)
        guard case .graph(let line) = card.pieces[1], case .graph(let pie) = card.pieces[2] else { return XCTFail("\(card.pieces)") }
        XCTAssertEqual(line.title, "Cost"); XCTAssertEqual(pie.kind, .parts)
    }

    /// The app turns a bar's place into a whole number: one from a model that has lost its way would end it.
    func testPlacesStayWithinReason() throws {
        let bars = try XCTUnwrap(GraphFigure(#"{"kind":"bars","series":[{"name":"A","values":[[2010,5],[1e300,7]]},{"name":"B","values":[[2010,1],[1e300,2]]}]}"#))
        XCTAssertEqual(bars.series.flatMap(\.dots).map(\.x), [0, 1, 0, 1])
        XCTAssertEqual(bars.labels.first, "2010")
        for t in [#"{"labels":["1","1e300"],"series":[{"name":"A","values":[1,2]},{"name":"B","values":[1,2]}]}"#,
                  #"{"kind":"line","values":[[1,2],[1e300,3]]}"#, #"{"kind":"points","labels":["1","1e300"],"values":[1,2]}"#, #"{"bars":[{"x":0.5,"y":1},{"x":0.7,"y":2}]}"#] {
            let g = try XCTUnwrap(GraphFigure(t), t)
            XCTAssertTrue(g.series.flatMap(\.dots).allSatisfy { abs($0.x) < 1e15 }, t)
            if g.kind == .bars { XCTAssertEqual(g.series[0].dots.map(\.x), [0, 1], t) }
        }
    }

    /// The bars and curves that follow a slider stay what they are.
    func testSumsStaySums() throws {
        let card = try XCTUnwrap(TouchCard(#"{"items":[{"slider":"litres","min":1,"max":20},{"chart":"bars","bars":[{"label":"A","value":"litres*9"},{"label":"B","value":12}]},{"chart":"litres*2","over":"litres"}]}"#))
        guard case .bars(_, let all, _) = card.pieces[1], case .curve = card.pieces[2] else { return XCTFail("\(card.pieces)") }
        XCTAssertEqual(all.count, 2)
    }

    func testLooseJSON() {
        XCTAssertEqual(LooseJSON.read("{a: .5, b: 'it\\'s', c: [1,2,], d: None, }")?.jsonString, JSONValue.parse(#"{"a":0.5,"b":"it's","c":[1,2],"d":null}"#)?.jsonString)
        XCTAssertEqual(LooseJSON.read(#"{"a":1,"b"#)?.jsonString, #"{"a":1}"#)
        XCTAssertEqual(LooseJSON.read(#"{"a":"say "#)?.jsonString, #"{"a":"say "}"#)
        XCTAssertEqual(LooseJSON.read("{a: 1e3,}")?["a"]?.doubleValue, 1000)
        XCTAssertNil(LooseJSON.read("nothing"))
    }
}
