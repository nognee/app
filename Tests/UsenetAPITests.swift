import Foundation
import Testing

struct UsenetAPITests {
    @Test func spotwebSubpathWithoutRewriteRules() throws {
        let connection = UsenetConnection(url: "https://example.test/spotweb/", apiKey: "a+b &c")
        let url = try connection.endpoint(spotweb: true, parameters: ["t": "search", "q": "a & b+c"])
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.path == "/spotweb/index.php")
        #expect(parts.queryItems?.first { $0.name == "page" }?.value == "newznabapi")
        #expect(parts.queryItems?.first { $0.name == "apikey" }?.value == "a+b &c")
        #expect(parts.queryItems?.first { $0.name == "q" }?.value == "a & b+c")
        #expect(parts.percentEncodedQuery?.contains("+") == false)
        #expect(parts.percentEncodedQuery?.contains("%2B") == true)
    }

    @Test func explicitEndpointsAndExistingQuery() throws {
        let connection = UsenetConnection(url: "https://example.test/spot/api?apikey=old&tenant=one", apiKey: "new")
        let url = try connection.endpoint(spotweb: true, parameters: ["t": "search"])
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.path == "/spot/api")
        #expect(parts.queryItems?.filter { $0.name == "apikey" }.count == 1)
        #expect(parts.queryItems?.first { $0.name == "tenant" }?.value == "one")
        #expect(parts.queryItems?.contains { $0.name == "page" } == false)
    }

    @Test func sabSubpath() throws {
        let connection = UsenetConnection(url: "http://example.test/sabnzbd", apiKey: "key")
        let url = try connection.endpoint(spotweb: false, parameters: ["mode": "queue"])
        #expect(url.path == "/sabnzbd/api")
        let explicit = UsenetConnection(url: "http://example.test/sabnzbd/api/", apiKey: "key")
        #expect(try explicit.endpoint(spotweb: false, parameters: [:]).path == "/sabnzbd/api")
    }

    @Test func invalidConfiguration() {
        for address in ["", "example.test", "file:///tmp/test", "https://user:pass@example.test", "https://example.test/#fragment"] {
            #expect(throws: UsenetError.self) {
                try UsenetConnection(url: address, apiKey: "key").endpoint(spotweb: false, parameters: [:])
            }
        }
        #expect(throws: UsenetError.self) {
            try UsenetConnection(url: "https://example.test", apiKey: " ").endpoint(spotweb: false, parameters: [:])
        }
    }

    @Test func spotwebFeedWithEscapesAndCDATA() throws {
        let xml = """
        <rss xmlns:newznab="http://www.newznab.com/DTD/2010/feeds/attributes/">
          <channel><title>Index</title><item>
            <title><![CDATA[Example & Test]]></title><guid isPermaLink="false">abc@test</guid>
            <category>Video &gt; Movie</category><pubDate>Sun, 20 Dec 2026</pubDate>
            <enclosure length="2147483648" />
            <newznab:attr name="category" value="2000" />
          </item></channel>
        </rss>
        """
        let spots = try SpotwebFeed.decode(Data(xml.utf8))
        let spot = try #require(spots.first)
        #expect(spots.count == 1)
        #expect(spot.id == "abc@test")
        #expect(spot.title == "Example & Test")
        #expect(spot.category == "Video > Movie")
        #expect(spot.bytes == 2_147_483_648)
    }

    @Test func emptyAndInvalidFeeds() throws {
        #expect(try SpotwebFeed.decode(Data("<rss><channel/></rss>".utf8)).isEmpty)
        for xml in ["<error code=\"100\" description=\"API key incorrect\"/>", "<html>Login</html>", "<rss><channel>"] {
            #expect(throws: UsenetError.self) { try SpotwebFeed.decode(Data(xml.utf8)) }
        }
    }

    @Test func queueAndHistoryWireFormat() throws {
        let queueJSON = """
        {"paused":false,"status":"Downloading","speed":"1.3 M","slots":[
          {"nzo_id":"queue-id","filename":"Example","status":"Downloading","percentage":"42.5","size":"1 GB"}
        ]}
        """
        let queue = try JSONDecoder().decode(SABQueue.self, from: Data(queueJSON.utf8))
        #expect(queue.slots.first?.title == "Example")
        #expect(queue.slots.first?.progress == 0.425)
        let historyJSON = """
        {"nzo_id":"history-id","name":"Example","status":"Failed","fail_message":"Missing articles","bytes":100}
        """
        let job = try JSONDecoder().decode(SABJob.self, from: Data(historyJSON.utf8))
        #expect(job.title == "Example")
        #expect(job.fail_message == "Missing articles")
    }
}
