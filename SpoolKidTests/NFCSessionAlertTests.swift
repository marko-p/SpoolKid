import CoreNFC
import Testing
@testable import SpoolKid

/// What the app says when iOS ends an NFC session.
struct NFCSessionAlertTests {
    @Test(arguments: [
        NFCReaderError.Code.readerSessionInvalidationErrorSessionTerminatedUnexpectedly,
        .readerSessionInvalidationErrorSystemIsBusy
    ])
    func iOSStoppingTheSessionTellsTheUserWhatToDo(code: NFCReaderError.Code) {
        #expect(NFCManager.invalidationAlert(for: NFCReaderError(code))
            == String(localized: "iOS stopped the NFC scan. Try again in a moment. If it keeps happening, restart your iPhone."))
    }

    @Test(arguments: [
        NFCReaderError.Code.readerSessionInvalidationErrorUserCanceled,
        .readerSessionInvalidationErrorFirstNDEFTagRead
    ])
    func anExpectedEndShowsNoAlert(code: NFCReaderError.Code) {
        #expect(NFCManager.invalidationAlert(for: NFCReaderError(code)) == nil)
    }

    @Test func anyOtherErrorKeepsTheSystemDescription() throws {
        let error = NFCReaderError(.readerSessionInvalidationErrorSessionTimeout)
        let alert = try #require(NFCManager.invalidationAlert(for: error))
        #expect(alert.contains(error.localizedDescription))
    }
}
