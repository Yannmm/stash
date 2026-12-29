//
//  StringCondenseTests.swift
//  StashTests
//

import Foundation
import Testing
@testable import Nustash

@Suite("String.condensations")
struct StringCondenseTests {
    let url = "https://cloud.jira.align-technology.example.com/jira/software/c/projects/ABC/boards/123?quickFilter=26693"

    @Test func emptySearchReturnsOnlyOriginal() {
        #expect(url.condensations(matching: "") == [url])
    }

    @Test func startsWithFullStringAndGetsStrictlyShorter() {
        let result = url.condensations(matching: "jira")
        #expect(result.first == url)
        #expect(result.count > 1)
        for (a, b) in zip(result, result.dropFirst()) {
            #expect(b.count < a.count)
        }
    }

    @Test func everyCandidateKeepsTheMatch() {
        for candidate in url.condensations(matching: "jira") {
            #expect(candidate.range(of: "jira", options: .caseInsensitive) != nil)
        }
    }

    @Test func shortStringIsNotCondensed() {
        let short = "https://jira.com"
        #expect(short.condensations(matching: "jira") == [short])
    }
}
