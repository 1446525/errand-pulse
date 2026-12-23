import XCTest

func assertError<E: Error & Equatable>(
    _ error: Error,
    equals expected: E,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    guard let typedError = error as? E else {
        XCTFail(
            "Expected \(E.self), got \(type(of: error)): \(error)",
            file: file,
            line: line
        )
        return
    }
    XCTAssertEqual(typedError, expected, file: file, line: line)
}
