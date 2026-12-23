import Foundation

/// Messages that are for the assistant itself ("hi", "what can you do?"): a web search for
/// those words only finds songs and dictionaries. Whole messages only, so a real question
/// that starts the same way is still searched.
public enum SmallTalk {
    public static func isSmallTalk(_ message: String) -> Bool {
        var words = message.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "'", with: "")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty, words.count <= 9 else { return false }
        // "hello there", "hey man"
        if lead.contains(words[0]), words.allSatisfy({ lead.contains($0) || tail.contains($0) }) { return true }
        // "hey, what can you do", "so who are you then", "ok thanks"
        while words.count > 1, let w = words.first, lead.contains(w) { words.removeFirst() }
        while words.count > 1, let w = words.last, tail.contains(w) { words.removeLast() }
        return phrases.contains(words.joined(separator: " "))
    }

    private static let lead: Set<String> = ["hi", "hey", "hello", "ok", "okay", "so", "well", "um", "yo", "and", "please"]
    private static let tail: Set<String> = ["please", "then", "exactly", "there", "again", "mate", "bro", "man", "today", "now"]
    private static let phrases: Set<String> = [
        "hi", "hey", "hello", "yo", "hiya", "gday", "sup", "good morning", "good afternoon", "good evening", "good night",
        "how are you", "how are you doing", "hows it going", "how is it going", "whats up", "are you", "are you there", "you there",
        "thanks", "thank you", "thanks a lot", "thank you so much", "thank you very much", "cheers", "ok", "okay", "cool", "nice", "great",
        "bye", "goodbye", "see you", "test", "testing",
        "help", "help me", "can you help", "can you help me", "how can you help", "how can you help me", "what can you help with",
        "what can you help me with", "what can you do", "what can you do for me", "what do you do", "what are you able to do",
        "what are you capable of", "what are your capabilities", "what are your features", "what can i ask", "what can i ask you",
        "what can this app do", "what does this app do", "how do you work", "how does this work", "how does this app work",
        "who are you", "what are you", "whats your name", "what is your name", "who made you", "who created you",
        "what model are you", "which model are you", "what ai are you", "what llm are you", "are you an ai", "are you a bot",
        "are you chatgpt", "are you claude", "tell me about yourself", "introduce yourself",
    ]
}
