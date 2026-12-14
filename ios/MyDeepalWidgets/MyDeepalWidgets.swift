import SwiftUI
import WidgetKit

@main
struct MyDeepalWidgetsBundle: WidgetBundle {
    var body: some Widget {
        BatteryWidget()
        ChargingLiveActivity()
    }
}
