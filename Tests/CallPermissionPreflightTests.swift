func testCallPermissionPreflight() {
    typealias P = CallPermissionPreflight
    func decision(_ active: Bool = true, _ requesting: Bool = false,
                  _ granted: Bool = false, _ undetermined: Bool = true,
                  _ purpose: String? = "Add selected audio to a consenting call.") -> P {
        P.decide(isActive: active, isRequesting: requesting, isGranted: granted,
                 isUndetermined: undetermined, purpose: purpose)
    }
    precondition(decision() == .request)
    precondition(P.decide(isActive: true, isRequesting: false, isGranted: false, isUndetermined: true, purpose: "Play a selected clip.", previousRequestInterrupted: true) == .interrupted)
    precondition(P.decide(isActive: true, isRequesting: false, isGranted: false, isUndetermined: true, purpose: "Play a selected clip.", previousRequestInterrupted: true, explicitRetry: true) == .request)
    precondition(P.decide(isActive: true, isRequesting: false, isGranted: false, isUndetermined: true, purpose: nil, previousRequestInterrupted: true, explicitRetry: true) == .missingPurpose)
    precondition(decision(true, false, false, true, nil) == .missingPurpose)
    precondition(decision(true, false, false, true, " \n\t ") == .missingPurpose)
    precondition(decision(false) == .inactive)
    precondition(decision(true, true) == .ignore)
    precondition(decision(true, false, true) == .ignore)
    precondition(decision(true, false, false, false, nil) == .openSettings)
}
testCallPermissionPreflight()
print("Call permission preflight: passed")
