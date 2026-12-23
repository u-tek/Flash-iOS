/*
 * ContactsTools.swift — looks people up in Contacts, and opens a text or an email ready to
 * send. Only the user can press Send: iOS shows its own composer and says what became of it.
 */

import Contacts
import Foundation
import HubKit

struct ContactsSearchTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "contacts_search",
                 description: "Look someone up in the user's contacts: name, phone numbers and email addresses. Only when the user asks for someone's details. message_draft and email_draft look names up themselves.",
                 parameters: ["type": "object",
                              "properties": ["query": ["type": "string", "description": "A name, nickname or company, or a phone number or email address to see whose it is"]],
                              "required": ["query"]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let query = (arguments["query"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return .error("Say who to look for.") }
        try await AddressBook.access()
        let found = try AddressBook.find(query)
        guard !found.isEmpty else { return ToolOutput("No contact matches “\(query)”." + AddressBook.limits) }
        var lines = found.prefix(8).map { p in
            ([p.name + (p.company.map { " (\($0))" } ?? "")]
                + p.phones.map { "  \($0.label): \($0.number)" }
                + p.emails.map { "  \($0.label): \($0.address)" }).joined(separator: "\n")
        }
        if found.count > 8 { lines.append("…and \(found.count - 8) more. Ask for a fuller name.") }
        return ToolOutput(lines.joined(separator: "\n"))
    }
}

struct MessageDraftTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "message_draft",
                 description: "Open a text message ready to send. The user checks it and presses Send; the result says whether they did.",
                 parameters: ["type": "object",
                              "properties": [
                                "to": ["type": "array", "items": ["type": "string"], "description": "Names from the user's contacts, or phone numbers"],
                                "text": ["type": "string", "description": "The message"],
                              ],
                              "required": ["to", "text"]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let text = arguments["text"]?.stringValue, !text.isEmpty else { return .error("Write the message in `text`.") }
        guard await Composer.canText else { return .error("This phone can't send texts: Messages isn't set up on it. Nothing was sent.") }
        let to = try await AddressBook.resolve(Recipient.list(arguments["to"]), for: .text)
        return await Composer.text(to: to.map(\.address), body: text).output(to)
    }
}

struct EmailDraftTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "email_draft",
                 description: "Open an email ready to send. The user checks it and presses Send; the result says whether they did.",
                 parameters: ["type": "object",
                              "properties": [
                                "to": ["type": "array", "items": ["type": "string"], "description": "Names from the user's contacts, or email addresses"],
                                "cc": ["type": "array", "items": ["type": "string"]],
                                "subject": ["type": "string"],
                                "body": ["type": "string", "description": "Plain text"],
                              ],
                              "required": ["to", "subject", "body"]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let body = arguments["body"]?.stringValue, !body.isEmpty else { return .error("Write the email in `body`.") }
        let to = try await AddressBook.resolve(Recipient.list(arguments["to"]), for: .email)
        let cc = try await AddressBook.resolve(Recipient.list(arguments["cc"]), for: .email)
        return await Composer.email(to: to.map(\.address), cc: cc.map(\.address), subject: arguments["subject"]?.stringValue ?? "", body: body).output(to + cc)
    }
}

private extension Composer.Outcome {
    func output(_ to: [AddressBook.Match]) -> ToolOutput {
        let who = to.isEmpty ? "" : " It was addressed to " + to.map { m in m.name.map { "\($0) (\(m.address))" } ?? m.address }.joined(separator: ", ") + "."
        switch self {
        case .sent: return ToolOutput("The user pressed Send.\(who) They could change it before sending.")
        case .saved: return ToolOutput("The user saved it as a draft in Mail. It wasn't sent.")
        case .cancelled: return ToolOutput("The user closed it without sending. Nothing was sent.")
        case .handedOver: return ToolOutput("The draft was opened in the user's mail app.\(who) Whether they send it can't be seen from here.")
        case .failed(let why): return .error("\(why) Nothing was sent.")
        }
    }
}

// MARK: - The address book

enum AddressBook {
    struct Person: Sendable {
        var name: String
        var nickname: String
        var company: String?
        var phones: [(label: String, number: String)]
        var emails: [(label: String, address: String)]
    }
    struct Match: Sendable {
        var name: String?
        var address: String
    }
    enum Kind { case text, email }

    private static let store = CNContactStore()
    private static let refused = ProviderError("Contacts access is off. The user can turn it on in the Settings app → Flash-MoE → Contacts, or give the number or address.")

    static func access() async throws {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: return
        case .denied, .restricted: throw refused
        default:
            // saying no comes back as an error
            guard (try? await store.requestAccess(for: .contacts)) == true else { throw refused }
        }
    }

    /// Said when nobody is found, if the user shared only some contacts.
    static var limits: String {
        CNContactStore.authorizationStatus(for: .contacts) == .limited ? " The user has shared only some of their contacts with the app." : ""
    }

    static func find(_ query: String) throws -> [Person] {
        let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
            + [CNContactNicknameKey, CNContactOrganizationNameKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey].map { $0 as CNKeyDescriptor }
        let who = Recipient(query) ?? .name(query)
        let predicate: NSPredicate
        switch who {
        case .email(let a): predicate = CNContact.predicateForContacts(matchingEmailAddress: a)
        case .phone(let n): predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: n))
        case .name(let n): predicate = CNContact.predicateForContacts(matchingName: n)
        }
        var found = try store.unifiedContacts(matching: predicate, keysToFetch: keys)
        if found.isEmpty, case .name(let n) = who {   // the search above knows names only
            let words = fold(n)
            try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
                if [c.nickname, c.organizationName].map(fold).contains(where: { $0 == words || (words.count > 2 && $0.contains(words)) }) { found.append(c) }
            }
        }
        return found.map(person)
    }

    /// Where to write to each of them. A name that nobody has, or several people, is an
    /// error that says so, for the model to ask about.
    static func resolve(_ who: [Recipient], for kind: Kind) async throws -> [Match] {
        var out: [Match] = []
        for r in who {
            switch r {
            case .email(let a): out.append(Match(address: a))
            case .phone(let n):
                if kind == .email { throw ProviderError("\(n) is a phone number, not an email address.") }
                out.append(Match(address: n))
            case .name(let n):
                try await access()
                let people = try find(n)
                let same = people.filter { fold($0.name) == fold(n) || fold($0.nickname) == fold(n) }
                let usable = (same.isEmpty ? people : same).compactMap { p -> Match? in
                    (kind == .text ? Recipient.textNumber(p.phones) : p.emails.first?.address).map { Match(name: p.name, address: $0) }
                }
                guard let first = usable.first else {
                    let missing = kind == .text ? "phone number" : "email address"
                    throw ProviderError((people.isEmpty ? "No contact matches “\(n)”.\(limits)" : "\(people[0].name) has no \(missing) in Contacts.") + " Ask the user for the \(missing).")
                }
                guard Set(usable.map(\.address)).count == 1 else {
                    throw ProviderError("Several contacts match “\(n)”: " + usable.prefix(6).map { "\($0.name ?? n) (\($0.address))" }.joined(separator: ", ")
                        + ". Ask the user which one, then use that number or address.")
                }
                out.append(first)
            }
        }
        return out
    }

    private static func person(_ c: CNContact) -> Person {
        let name = CNContactFormatter.string(from: c, style: .fullName) ?? c.organizationName
        return Person(name: name, nickname: c.nickname,
                      company: c.organizationName.isEmpty || c.organizationName == name ? nil : c.organizationName,
                      phones: c.phoneNumbers.map { (label($0.label, or: "phone"), $0.value.stringValue) },
                      emails: c.emailAddresses.map { (label($0.label, or: "email"), $0.value as String) })
    }

    private static func label(_ l: String?, or plain: String) -> String {
        guard let l, !l.isEmpty else { return plain }
        return CNLabeledValue<NSString>.localizedString(forLabel: l)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).trimmingCharacters(in: .whitespaces)
    }
}
