//
//  GyroListener.swift
//  OwOTrack
//
//  Created by Ferdinand Martini on 04.04.21.
//

import Foundation
import CoreMotion

//receives motion readings as big-endian floats: rotation (x y z w), rotation rate and acceleration (x y z).
//The client sends them to the server; on the watch, the relay sends them to the iPhone
protocol MotionSink: AnyObject {
    func provideRot(rot: [Data])
    func provideGyro(gyro: [Data])
    func provideAccel(accel: [Data])
}

//where a tracking session gets its motion readings: this device's sensors (GyroHandler),
//or for the watch's session that the iPhone relays, the watch's readings (RelayedWatchMotion)
protocol MotionSource: AnyObject {
    //whether the orientation can be corrected with the magnetometer
    var magnetometerCorrectionAvailable: Bool { get }
    func startUpdates(sink: MotionSink, useMagn: Bool)
    func stopUpdates()
}

//Singleton that queries and provides sensor data
public class GyroHandler: MotionSource {
    
    var mmanager = CMMotionManager()
    static var instance : GyroHandler?
    var motionAvailable = false
    var accelerometerAvailable = false
    var gyroAvailable = false
    var magnetometerAvailable = false

    //whether the orientation can be corrected with the magnetometer (the mode the magnetometer switch turns on).
    //Not on a device without a magnetometer, such as Apple Watch Series 4. Asked each time: Core Motion says
    //a reference frame can also be unavailable for a while
    var magnetometerCorrectionAvailable: Bool {
        #if DEBUG
        if ConnectionModel.screenshotAction != nil {
            return true
        }
        #endif
        return CMMotionManager.availableAttitudeReferenceFrames().contains(.xArbitraryCorrectedZVertical)
    }

    private init() {
        motionAvailable = mmanager.isDeviceMotionAvailable
        accelerometerAvailable = mmanager.isAccelerometerAvailable
        gyroAvailable = mmanager.isGyroAvailable
        magnetometerAvailable = mmanager.isMagnetometerAvailable
        #if DEBUG
        //App Store screenshots come from the simulator, which has no motion sensors: show them like on a real device
        if ConnectionModel.screenshotAction != nil {
            motionAvailable = true
            accelerometerAvailable = true
            gyroAvailable = true
            magnetometerAvailable = true
        }
        #endif
    }
    
    func startUpdates(sink client: MotionSink, useMagn: Bool) {
        let sensorQueue = OperationQueue()
        sensorQueue.name = "SensorQueue"
        sensorQueue.maxConcurrentOperationCount = 1 //OperationQueue is concurrent by default; handle sensor updates one at a time, in order
        #if os(watchOS)
        //50 Hz: the watch's readings reach the server through the iPhone 20 times a second, the newest of each kind,
        //so measuring faster would only cost battery
        let interval = 0.02
        #else
        let interval = 0.01
        #endif
        mmanager.deviceMotionUpdateInterval = interval
        mmanager.gyroUpdateInterval = interval
        mmanager.accelerometerUpdateInterval = interval
        //the corrected frame needs a magnetometer, and Core Motion leaves it to the app to only ask for an available frame.
        //Asked for it anyway, Apple Watch Series 4 (no magnetometer) sent no orientation, only the acceleration, and the
        //tracker didn't turn in SlimeVR
        let frame: CMAttitudeReferenceFrame = useMagn && magnetometerCorrectionAvailable ? .xArbitraryCorrectedZVertical : .xArbitraryZVertical
        let errors = SensorErrorLog()
        mmanager.startDeviceMotionUpdates(using: frame, to: sensorQueue, withHandler: { (MotionData, error) in
            if let md = MotionData {
                let quat = md.attitude.quaternion
                let data = [Data(bigEndian: Float(quat.x)), Data(bigEndian: Float(quat.y)), Data(bigEndian: Float(quat.z)), Data(bigEndian: Float(quat.w))]
                client.provideRot(rot: data)
            }
            errors.report("orientation", error)
        })
        mmanager.startGyroUpdates(to: sensorQueue, withHandler: { (gyroData, error) in
            if let gd = gyroData {
                let rate = gd.rotationRate
                let data = [Data(bigEndian: Float(rate.x)), Data(bigEndian: Float(rate.y)), Data(bigEndian: Float(rate.z))]
                client.provideGyro(gyro: data)
            }
            errors.report("gyroscope", error)
        })
        mmanager.startAccelerometerUpdates(to: sensorQueue, withHandler: { (accelData, error) in
            if let ad = accelData {
                let accel = ad.acceleration
                let data = [Data(bigEndian: Float(accel.x)), Data(bigEndian: Float(accel.y)), Data(bigEndian: Float(accel.z))]
                client.provideAccel(accel: data)
            }
            errors.report("accelerometer", error)
        })
    }
    
    func stopUpdates() {
        mmanager.stopDeviceMotionUpdates()
        mmanager.stopGyroUpdates()
        mmanager.stopAccelerometerUpdates()
    }
    
    static func getInstance() -> GyroHandler {
        if (instance == nil) {
            instance = GyroHandler()
        }
        return instance!
    }
}

//logs the first error of each sensor per start: Core Motion can report one with every reading.
//Used on the sensor queue only, which handles one update at a time
private final class SensorErrorLog {
    private var reported: Set<String> = []

    func report(_ sensor: String, _ error: Error?) {
        guard let error = error, reported.insert(sensor).inserted else {
            return
        }
        Logger.getInstance().addEntry("Couldn't read the \(sensor): \(error.localizedDescription)")
    }
}
