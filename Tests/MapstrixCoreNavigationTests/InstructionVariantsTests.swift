import MapstrixCoreNavigation
import XCTest

final class InstructionVariantsTests: XCTestCase {
    private func instruction(_ json: String) throws -> VisualInstruction { try JSONDecoder().decode(VisualInstruction.self, from: Data(json.utf8)) }

    func testLongestFirstWithoutRepeats() throws {
        let i = try instruction(#"{"text":"Great Portland Street / A4201","type":"turn","modifier":"left","components":[{"type":"text","text":"Great Portland Street","abbr":"Gt Portland St"},{"type":"delimiter","text":"/"},{"type":"icon","text":"A4201"}]}"#)
        XCTAssertEqual(i.textVariants, ["Great Portland Street / A4201", "Gt Portland St/A4201", "Gt Portland St"])
    }

    func testPlainText() throws {
        XCTAssertEqual(try instruction(#"{"text":"Strand","type":"turn","components":[{"type":"text","text":"Strand"}]}"#).textVariants, ["Strand"])
    }
}
