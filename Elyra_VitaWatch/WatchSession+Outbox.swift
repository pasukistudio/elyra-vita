import WatchConnectivity

extension WCSession {
    /// `transferUserInfo` wartet auf der Uhr, bis das iPhone erreichbar ist. Ist es
    /// das schon, weckt eine direkte Nachricht die App auch im Hintergrund sofort.
    /// Die ID im Eintrag macht die doppelte Zustellung unschädlich. Liegt dieselbe
    /// Übertragung noch beim System, kommt keine zweite dazu: Sonst stauten sich
    /// bei langer Trennung Kopien, die später alle auf einmal ankämen.
    func deliver(_ info: [String: Any]) {
        if !WatchOutbox.isOutstanding(info, in: outstandingUserInfoTransfers.map(\.userInfo)) {
            transferUserInfo(info)
        }
        if isReachable {
            // Scheitert die Nachricht, geht sie mit der nächsten Runde (spätestens
            // nach `WatchOutbox.reachableResendAfter`) noch einmal raus.
            sendMessage(info, replyHandler: nil, errorHandler: nil)
        }
    }
}
