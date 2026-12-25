import XCTest
@testable import Fantex

final class SocketIOFrameTests: XCTestCase {
    func testDecodesEngineIOHandshake() {
        let frame = #"0{"sid":"abc123","upgrades":[],"pingInterval":20000,"pingTimeout":25000,"maxPayload":1000000}"#
        let packets = SocketIOFrame.decode(frame: frame)
        XCTAssertEqual(packets, [.open(EngineIOHandshake(sid: "abc123", pingInterval: 20000, pingTimeout: 25000))])
    }

    func testDecodesMultiplePacketsInOneFrame() {
        let packets = SocketIOFrame.decode(frame: "2\u{1e}42[\"jam:state\",{\"roomId\":\"x\"}]")
        XCTAssertEqual(packets.count, 2)
        XCTAssertEqual(packets[0], .ping)

        guard case .message(let body) = packets[1] else {
            return XCTFail("expected a Socket.IO message")
        }
        guard case .event(let name, let arguments, let ackId) = SocketIOFrame.decodeSocketIOPacket(body) else {
            return XCTFail("expected an event packet")
        }
        XCTAssertEqual(name, "jam:state")
        XCTAssertNil(ackId)
        XCTAssertEqual(arguments.count, 1)
        XCTAssertEqual(String(data: arguments[0], encoding: .utf8), #"{"roomId":"x"}"#)
    }

    func testDecodesNamespaceConnect() {
        XCTAssertEqual(SocketIOFrame.decodeSocketIOPacket(#"0{"sid":"sock-1"}"#), .connect(serverSid: "sock-1"))
        XCTAssertEqual(SocketIOFrame.decodeSocketIOPacket("0"), .connect(serverSid: nil))
    }

    func testDecodesEventWithAckId() {
        // Socket.IO layout: type "2" (EVENT), ack id "27", then the JSON array.
        let packet = SocketIOFrame.decodeSocketIOPacket(#"227["presence:update",{"ok":true}]"#)
        guard case .event(let name, let arguments, let ackId) = packet else {
            return XCTFail("expected an event packet")
        }
        XCTAssertEqual(name, "presence:update")
        XCTAssertEqual(ackId, 27)
        XCTAssertEqual(String(data: arguments[0], encoding: .utf8), #"{"ok":true}"#)
    }

    func testDecodesAckWithMultiDigitId() {
        let packet = SocketIOFrame.decodeSocketIOPacket(#"312["ok",{"a":1}]"#)
        guard case .ack(let id, let arguments) = packet else {
            return XCTFail("expected an ack packet")
        }
        XCTAssertEqual(id, 12)
        XCTAssertEqual(arguments.count, 2)
        XCTAssertEqual(String(data: arguments[1], encoding: .utf8), #"{"a":1}"#)
    }

    func testDecodesConnectError() {
        XCTAssertEqual(
            SocketIOFrame.decodeSocketIOPacket(#"4{"message":"UNAUTHORIZED"}"#),
            .connectError(message: "UNAUTHORIZED")
        )
        XCTAssertEqual(
            SocketIOFrame.decodeSocketIOPacket(#"4"forbidden""#),
            .connectError(message: "forbidden")
        )
    }

    func testDecodesPingPongAndClose() {
        XCTAssertEqual(SocketIOFrame.decode(frame: "2"), [.ping])
        XCTAssertEqual(SocketIOFrame.decode(frame: "3"), [.pong])
        XCTAssertEqual(SocketIOFrame.decode(frame: "1"), [.close])
        XCTAssertEqual(SocketIOFrame.encodePong(), "3")
        XCTAssertEqual(SocketIOFrame.encodeConnect(), "40")
        XCTAssertEqual(SocketIOFrame.encodeDisconnect(), "41")
    }

    func testEncodesEventWithAckId() throws {
        let frame = try SocketIOFrame.encodeEvent(
            name: "jam:control",
            arguments: [["action": "play", "roomId": "r1"]],
            ackId: 7
        )
        XCTAssertTrue(frame.hasPrefix(#"427["jam:control","#))
        XCTAssertTrue(frame.contains(#""action":"play""#))
    }

    func testEncodesEventWithoutAck() throws {
        let frame = try SocketIOFrame.encodeEvent(name: "presence:update", arguments: [])
        XCTAssertEqual(frame, #"42["presence:update"]"#)
    }

    func testSplitLeadingDigits() {
        let withId = SocketIOFrame.splitLeadingDigits(#"12["a"]"#)
        XCTAssertEqual(withId.0, 12)
        XCTAssertEqual(withId.1, #"["a"]"#)

        let withoutId = SocketIOFrame.splitLeadingDigits(#"["a"]"#)
        XCTAssertNil(withoutId.0)
        XCTAssertEqual(withoutId.1, #"["a"]"#)
    }

    func testSocketURLDerivation() {
        XCTAssertEqual(
            WebSocketManager.socketURL(baseURL: URL(string: "http://127.0.0.1:8080")!)?.absoluteString,
            "ws://127.0.0.1:8080/socket.io/?EIO=4&transport=websocket"
        )
        XCTAssertEqual(
            WebSocketManager.socketURL(baseURL: URL(string: "https://api.fantex.app/v1")!)?.absoluteString,
            "wss://api.fantex.app/v1/socket.io/?EIO=4&transport=websocket"
        )
        XCTAssertNil(WebSocketManager.socketURL(baseURL: URL(string: "ftp://example.com")!))
    }
}
