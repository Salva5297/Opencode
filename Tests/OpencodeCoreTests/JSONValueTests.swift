import XCTest
@testable import OpencodeCore

final class JSONValueTests: XCTestCase {
    func testParsesObjectAndSubscript() {
        let value = Fixture.json(#"{"a":1,"b":"dos","c":true,"d":null,"e":[1,2]}"#)
        XCTAssertEqual(value["a"]?.doubleValue, 1)
        XCTAssertEqual(value["a"]?.intValue, 1)
        XCTAssertEqual(value["b"]?.stringValue, "dos")
        XCTAssertEqual(value["c"]?.boolValue, true)
        XCTAssertEqual(value["d"], .null)
        XCTAssertEqual(value["e"]?.arrayValue?.count, 2)
        XCTAssertNil(value["no-existe"])
    }

    func testSubscriptOnNonObjectIsNil() {
        XCTAssertNil(Fixture.json("[1,2]")["a"])
        XCTAssertNil(Fixture.json(#""texto""#)["a"])
    }

    func testBoolValueCoercion() {
        XCTAssertEqual(Fixture.json(#""true""#).boolValue, true)
        XCTAssertEqual(Fixture.json(#""false""#).boolValue, false)
        XCTAssertEqual(Fixture.json("0").boolValue, false)
        XCTAssertEqual(Fixture.json("1").boolValue, true)
        XCTAssertNil(Fixture.json("null").boolValue)
    }

    func testDoubleAndIntCoercion() {
        XCTAssertEqual(Fixture.json(#""12""#).intValue, 12)
        XCTAssertEqual(Fixture.json("12.9").intValue, 12)
        XCTAssertEqual(Fixture.json("true").doubleValue, 1)
        XCTAssertNil(Fixture.json(#""no-numero""#).doubleValue)
        XCTAssertNil(Fixture.json("null").doubleValue)
    }

    func testNumbersAreNotDecodedAsBool() {
        // `1` tiene que llegar como número, no como booleano.
        XCTAssertEqual(Fixture.json("1"), .number(1))
    }

    func testRoundTripKeepsShape() throws {
        let original = Fixture.json(#"{"a":[1,"dos",true,null],"b":{"c":0.5}}"#)
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: data), original)
    }

    func testDataFromDictionaryBuildsRequestBody() throws {
        let data = try JSONValue.data(from: ["text": "hola", "size": ["cols": 80]])
        let value = Fixture.json(String(decoding: data, as: UTF8.self))
        XCTAssertEqual(value["text"]?.stringValue, "hola")
        XCTAssertEqual(value["size"]?["cols"]?.intValue, 80)
    }

    func testInvalidJSONIsNil() {
        XCTAssertNil(JSONValue.parse(Data("no es json".utf8)))
        XCTAssertNil(JSONValue.parse(Data("{\"a\":".utf8)))
    }
}
