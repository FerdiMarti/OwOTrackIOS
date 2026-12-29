//
//  OldDriverCompatibilityTests.swift
//  OwOTrackTests
//
//  The app must keep working with the old owoTrack PC driver, not only with SlimeVR.
//  These tests connect to a fake server that behaves like that driver.
//

import Foundation
import Testing
@testable import OwOTrack_iOS

extension OwOTrackTests {
    @Suite("Old owoTrack driver compatibility", .timeLimit(.minutes(1)))
    struct OldDriver {

        @Test("connects with the short handshake after SlimeVR's handshake went unanswered")
        func connects() async throws {
            let server = FakeServer(mode: .oldDriver)
            defer { server.stop() }
            try await withTracking(port: server.port) { _, ui in
                #expect(await waitUntil(5) { ui.lastState == "connected" })
                #expect(await waitUntil { ui.serverTypes == [.owoTrackDriver] })   //recognised by its answer to the short handshake
                let handshakes = server.received(type: 3)
                //7 SlimeVR handshakes the driver can't read, then the short one it answers
                #expect(handshakes.prefix(7).allSatisfy { $0.raw.count > 28 })
                #expect(handshakes.count >= 8)
                #expect(handshakes.dropFirst(7).allSatisfy { $0.raw.count <= 28 })
            }
        }

        @Test("gets only packets it knows, never SlimeVR-only ones")
        func onlyKnownPackets() async throws {
            let server = FakeServer(mode: .oldDriver)
            defer { server.stop() }
            try await withTracking(port: server.port) { service, ui in
                #expect(await waitUntil(5) { ui.lastState == "connected" })
                let client = try #require(service.client)
                for _ in 0..<10 {
                    client.provideRot(rot: floats(0, 0, 0, 1))
                    client.provideGyro(gyro: floats(0, 0, 0.5))
                    client.provideAccel(accel: floats(0, 0, -9.81))
                }
                client.provideButtonPushed(volumeUp: true)
                client.provideButtonPushed(volumeUp: false)
                client.provideBatteryLevel(level: 0.5)
                #expect(await waitUntil { server.received(type: 60).count == 2 })
                await pause(0.3)
                let types = Set(server.received.map(\.packet.type))
                //handshake, rotation, gyro, acceleration, battery, sensor description (ignored by the driver), button, magnetometer state
                #expect(types.isSubset(of: [1, 2, 3, 4, 12, 15, 60, 61]))
                #expect(types.isSuperset(of: [1, 2, 4, 60, 61]))
            }
        }

        @Test("its magnetometer switch works in both directions")
        func magnetometerSwitch() async throws {
            let server = FakeServer(mode: .oldDriver)
            defer { server.stop() }
            try await withTracking(port: server.port) { service, ui in
                #expect(await waitUntil(5) { ui.lastState == "connected" })
                //the app tells the driver whether the magnetometer is on when connecting
                #expect(await waitUntil { server.received(type: 61).last?.packet.payload == [0, UInt8(ascii: "y")] })
                //the driver's overlay switches it off: a little-endian packet 62 with a 2-byte 'n'
                server.sendRaw(driverPacket(type: 62, payload: littleEndianChar("n")))
                #expect(await waitUntil { service.magnetometer == false })
                #expect(ui.magnetometerToggles == [false])
            }
        }

        //Apple Watch Series 4: asked for the magnetometer, it got no orientation at all, only the acceleration
        @Test("on a device without a magnetometer it stays off, and the driver is told so")
        func noMagnetometer() async throws {
            let server = FakeServer(mode: .oldDriver)
            defer { server.stop() }
            let motion = FakeMotion(magnetometerAvailable: false)
            try await withTracking(port: server.port, motion: motion) { service, ui in
                #expect(await waitUntil(5) { ui.lastState == "connected" })
                //started with the magnetometer on (an older watch app, or the setting saved before): measures without it
                #expect(await waitUntil { server.received(type: 61).last?.packet.payload == [0, UInt8(ascii: "n")] })
                #expect(service.magnetometer == false)
                #expect(motion.startModes == [false])
                #expect(Logger.getInstance().get().contains("No magnetometer on this device"))
                //the driver's overlay switches it on: it stays off, and the driver learns that, as from the Android app
                server.sendRaw(driverPacket(type: 62, payload: littleEndianChar("y")))
                #expect(await waitUntil { server.received(type: 61).count == 2 })
                #expect(server.received(type: 61).last?.packet.payload == [0, UInt8(ascii: "n")])
                #expect(service.magnetometer == false)
                #expect(motion.startModes == [false])
                #expect(ui.magnetometerToggles.isEmpty)
            }
        }

        @Test("its little-endian packets are read: the byte order is detected, vibrations arrive")
        func littleEndian() async throws {
            let server = FakeServer(mode: .oldDriver)
            defer { server.stop() }
            try await withTracking(port: server.port) { service, ui in
                #expect(await waitUntil(5) { ui.lastState == "connected" })
                let client = try #require(service.client)
                #expect(await waitUntil { !client.receivingBigEndian })     //from its heartbeats
                //duration, frequency, amplitude
                server.sendRaw(driverPacket(type: 2, payload: littleEndianBytes(Float(0.5)) + littleEndianBytes(Float(0.25)) + littleEndianBytes(Float(0.75))))
                #expect(await waitUntil { FakeHardware.events.contains("vibrate f=0.25 a=0.75 d=0.5") })
                #expect(!client.receivingBigEndian)
            }
        }
    }
}
