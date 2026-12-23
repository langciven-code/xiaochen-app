import Capacitor
import CoreMotion

// 读今天的步数(用CoreMotion的CMPedometer,不需要HealthKit授权,免费开发者账号也能用)
@objc(StepCounterPlugin)
public class StepCounterPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "StepCounterPlugin"
    public let jsName = "StepCounter"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "getTodaySteps", returnType: CAPPluginReturnPromise)
    ]
    let pedometer = CMPedometer()

    @objc func getTodaySteps(_ call: CAPPluginCall) {
        guard CMPedometer.isStepCountingAvailable() else {
            call.resolve(["steps": 0, "available": false])
            return
        }
        let start = Calendar.current.startOfDay(for: Date())
        pedometer.queryPedometerData(from: start, to: Date()) { data, error in
            if let data = data {
                call.resolve(["steps": data.numberOfSteps.intValue, "available": true])
            } else {
                call.resolve(["steps": 0, "available": false])
            }
        }
    }
}
