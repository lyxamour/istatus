import XCTest
import IstatusCore
@testable import Net

/// 按 SDK <net/if.h> 的 if_msghdr2 + sockaddr_dl 布局手工构造 NET_RT_IFLIST2 假缓冲。
final class RouteTableParserTests: XCTestCase {
    /// 构造一条 RTM_IFINFO2 消息：if_msghdr2 头（含 if_data64）后跟 sockaddr_dl 携带接口名。
    private func makeMessage(index: UInt16, ibytes: UInt64, obytes: UInt64, name: String) -> [UInt8] {
        var message = [UInt8](repeating: 0, count: MemoryLayout<if_msghdr2>.size + 20)
        let messageLength = message.count
        message.withUnsafeMutableBytes { bytes in
            let header = bytes.bindMemory(to: if_msghdr2.self)
            header[0].ifm_msglen = UInt16(messageLength)
            header[0].ifm_type = u_char(RTM_IFINFO2)
            header[0].ifm_addrs = Int32(RTA_IFP)
            header[0].ifm_index = index
            header[0].ifm_data.ifi_ibytes = ibytes
            header[0].ifm_data.ifi_obytes = obytes
            let sdl = (bytes.baseAddress! + MemoryLayout<if_msghdr2>.size).assumingMemoryBound(to: sockaddr_dl.self)
            sdl.pointee.sdl_len = 20
            sdl.pointee.sdl_family = sa_family_t(AF_LINK)
            sdl.pointee.sdl_index = index
            sdl.pointee.sdl_nlen = UInt8(name.utf8.count)
            withUnsafeMutableBytes(of: &sdl.pointee.sdl_data) { $0.copyBytes(from: name.utf8) }
        }
        return message
    }

    func testParsesNameAndCounters() throws {
        let buffer = makeMessage(index: 6, ibytes: 123_456, obytes: 654_321, name: "en0")
        let parsed = NetReader.parseInterfaceCounters(buffer)
        XCTAssertEqual(parsed, [InterfaceCounters(name: "en0", ibytes: 123_456, obytes: 654_321)])
    }

    func testSkipsNonIfInfoMessages() throws {
        var message = makeMessage(index: 4, ibytes: 1, obytes: 2, name: "en0")
        message.withUnsafeMutableBytes { bytes in
            bytes.bindMemory(to: if_msghdr2.self)[0].ifm_type = u_char(RTM_NEWMADDR2)
        }
        XCTAssertEqual(NetReader.parseInterfaceCounters(message), [])
    }

    func testSkipsMessageWithoutIfpAddress() throws {
        var message = makeMessage(index: 4, ibytes: 1, obytes: 2, name: "en0")
        message.withUnsafeMutableBytes { bytes in
            bytes.bindMemory(to: if_msghdr2.self)[0].ifm_addrs = 0
        }
        XCTAssertEqual(NetReader.parseInterfaceCounters(message), [])
    }

    func testParsesConcatenatedMessages() {
        let buffer = makeMessage(index: 1, ibytes: 10, obytes: 20, name: "en0")
            + makeMessage(index: 2, ibytes: 30, obytes: 40, name: "utun3")
        XCTAssertEqual(NetReader.parseInterfaceCounters(buffer), [
            InterfaceCounters(name: "en0", ibytes: 10, obytes: 20),
            InterfaceCounters(name: "utun3", ibytes: 30, obytes: 40),
        ])
    }
}
