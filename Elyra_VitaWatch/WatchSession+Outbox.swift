import WatchConnectivity

extension WCSession {
    /// `transferUserInfo` wartet auf der Uhr, bis das iPhone erreichbar ist. Ist es
    /// das schon, weckt eine direkte Nachricht die App auch im Hintergrund sofort.
    /// Die ID im Eintrag macht die doppelte Zustellung unschädlich.
    func deliver(_ info: [String: Any]) {
        transferUserInfo(info)
        if isReachable {
            sendMessage(info, replyHandler: nil, errorHandler: nil)
        }
    }
}
