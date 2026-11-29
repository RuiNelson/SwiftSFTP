@testable import SwiftSFTP
import Foundation
import Testing

@Suite("SFTPClient from a URL")
struct ClientURLTests {
    private func urlError(_ text: String) async -> SFTPURLError? {
        await connectionError(text) as? SFTPURLError
    }

    private func connectionError(_ text: String) async -> any Error? {
        do {
            _ = try await SFTPClient(text, loginTimeOut: 2)
            return nil
        }
        catch {
            return error
        }
    }

    @Test
    func rejectsOtherSchemes() async {
        #expect(await urlError("http://bob:pw@localhost") == .invalidScheme)
        #expect(await urlError("bob:pw@localhost") == .invalidScheme)
    }

    @Test
    func rejectsAPath() async {
        #expect(await urlError("sftp://bob:pw@localhost/home/bob") == .hasPath)
    }

    @Test
    func rejectsMissingParts() async {
        #expect(await urlError("sftp://bob:pw@") == .missingMandatoryPart("host"))
        #expect(await urlError("sftp://localhost") == .missingMandatoryPart("user"))
        #expect(await urlError("sftp://bob@localhost") == .missingMandatoryPart("password"))
    }

    @Test
    func rejectsTextThatIsNotAURL() async {
        #expect(await urlError("sftp://bob:pw@local host") == .couldNotBeParsed)
    }

    @Test(arguments: [
        "sftp://bob:pw@127.0.0.1:1",
        "sftp://bob:p%40ss%3Aword@127.0.0.1:1/",
        "SFTP://bob:pw@[::1]:1",
    ])
    func wellFormedURLsGetPastParsing(text: String) async {
        // Nothing listens on port 1: the error is the connection's, neither the URL's nor the configuration's.
        let error = await connectionError(text)
        #expect(error != nil)
        #expect(!(error is SFTPURLError))
        #expect(!(error is SFTPClientInvalidConfig), "\(String(describing: error))")
    }

    @Test
    func rejectsEmptyIPv6Brackets() async {
        // The brackets of an IPv6 literal are not part of the hostname: without an address inside, there is no host.
        #expect(await urlError("sftp://bob:pw@[]:1") == .missingMandatoryPart("host"))
    }
}
