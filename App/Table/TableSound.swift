import Foundation
import KanevasCore

/// The sound of the table mode, held by the table and not by its page: it goes on when the page's process ends, and the page
/// asks what plays when it is back.
final class TableSound: ObservableObject {
    let events = PageEvents()
    private let board: SoundBoard

    init(media: @escaping (String) -> URL?) {
        board = SoundBoard(output: AudioEngine(), media: media)
        board.onEvent = { [events] in events.send($0) }
    }

    /// Takes the messages `son` and leaves the others to `next`.
    func receiver(orElse next: @escaping BridgeGate.Receiver) -> BridgeGate.Receiver {
        { [board] message, reply in
            if message.type == SoundOrder.messageType { reply(board.take(message)) } else { next(message, reply) }
        }
    }
}
