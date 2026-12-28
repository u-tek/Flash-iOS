/*
 * PCRisk.swift — which steps on the PC's screen wait for the user's yes.
 *
 * The PC decides it too, right before it does a step (pc/screenrisk.go), with the same words and
 * the same rules: a test in pc/ compares both, and the steps in PCRiskTests are run through both. So
 * neither the model nor what's written on the screen can talk its way past.
 */

import Foundation

/// One thing done with the mouse or the keyboard. Places are parts of the screen, 0 to 1.
public struct PCAct: Codable, Equatable, Sendable {
    public enum Do: String, Codable, Sendable, CaseIterable { case click, double, right, drag, scroll, type, key }
    public var `do`: Do
    public var screen = 0
    public var x = 0.0, y = 0.0, x2 = 0.0, y2 = 0.0
    /// Scrolling: how far, down is more than 0.
    public var by = 0
    public var text = ""
    /// "ctrl+c"
    public var keys = ""
    /// What it's for, in the model's words.
    public var says = ""
    /// The model says so itself.
    public var unsure = false

    public init(_ what: Do, x: Double = 0, y: Double = 0, x2: Double = 0, y2: Double = 0, by: Int = 0, text: String = "", keys: String = "", says: String = "", unsure: Bool = false, screen: Int = 0) {
        `do` = what; self.x = x; self.y = y; self.x2 = x2; self.y2 = y2; self.by = by; self.text = text; self.keys = keys; self.says = says; self.unsure = unsure; self.screen = screen
    }
    private enum CodingKeys: String, CodingKey { case `do`, screen, x, y, x2, y2, by, text, keys, says, unsure }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        `do` = try c.decode(Do.self, forKey: .do)
        screen = try c.decodeIfPresent(Int.self, forKey: .screen) ?? 0
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        x2 = try c.decodeIfPresent(Double.self, forKey: .x2) ?? 0
        y2 = try c.decodeIfPresent(Double.self, forKey: .y2) ?? 0
        by = try c.decodeIfPresent(Int.self, forKey: .by) ?? 0
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        keys = try c.decodeIfPresent(String.self, forKey: .keys) ?? ""
        says = try c.decodeIfPresent(String.self, forKey: .says) ?? ""
        unsure = try c.decodeIfPresent(Bool.self, forKey: .unsure) ?? false
    }
}

/// What's under the mouse there, or what has the keyboard.
public struct PCSpot: Codable, Equatable, Sendable {
    /// The program's file, without .exe.
    public var app = ""
    public var title = "", name = "", id = "", kind = ""
    public var password = false
    /// It could be looked at.
    public var known = false

    public init(app: String = "", title: String = "", name: String = "", id: String = "", kind: String = "", password: Bool = false, known: Bool = false) {
        self.app = app; self.title = title; self.name = name; self.id = id; self.kind = kind; self.password = password; self.known = known
    }
    private enum CodingKeys: String, CodingKey { case app, title, name, id, kind, password, known }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = try c.decodeIfPresent(String.self, forKey: .app) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        password = try c.decodeIfPresent(Bool.self, forKey: .password) ?? false
        known = try c.decodeIfPresent(Bool.self, forKey: .known) ?? false
    }
}

public enum PCRisk {
    /// Why a step asks. What the PC says and this phone doesn't know yet counts as unsure.
    public enum Need: String, Codable, Sendable, CaseIterable {
        case send, buy, delete, install, signin, settings, terminal, password, confirm, open, move, keys, unsure, new

        public init(from decoder: Decoder) throws { self = Need(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unsure }

        /// On the card, after what the step is.
        public var word: String {
            switch self {
            case .send: "Sends"
            case .buy: "Pays"
            case .delete: "Deletes"
            case .install: "Installs or allows"
            case .signin: "Signs in"
            case .settings: "Settings"
            case .terminal: "Terminal"
            case .password: "Password"
            case .confirm: "Confirms"
            case .open: "Opens"
            case .move: "Moves"
            case .keys: "Shortcut"
            case .unsure: "Not sure"
            case .new: "New program"
            }
        }
    }

    // Words on what's pressed, in the languages Windows is likely to be in. Each is a word or a few
    // words in a row, in small letters without marks.
    static let sendWords = "send|sends|sending|submit|post|publish|share|reply|reply all|forward|tweet|repost|comment|upload|invite|call|dial|broadcast|go live|merge|push|commit|deploy|senden|absenden|teilen|veröffentlichen|antworten|allen antworten|weiterleiten|hochladen|anrufen|einladen|verzenden|versturen|verstuur|delen|plaatsen|beantwoorden|doorsturen|uploaden|bellen|uitnodigen|envoyer|partager|publier|répondre|transférer|appeler|inviter|téléverser|enviar|compartir|publicar|responder|reenviar|llamar|invitar|subir|invia|condividi|pubblica|rispondi|inoltra|chiama|invita|carica|partilhar|compartilhar|encaminhar|ligar|convidar|carregar|wyślij|udostępnij|opublikuj|odpowiedz"
    static let buyWords = "buy|buy now|pay|pay now|payment|purchase|order|place order|checkout|check out|subscribe|donate|bid|book|book now|reserve|add to cart|add to basket|upgrade|card number|credit card|cvv|cvc|iban|kaufen|jetzt kaufen|bezahlen|zahlen|bestellen|spenden|abonnieren|buchen|reservieren|in den warenkorb|kopen|betalen|afrekenen|doneren|abonneren|boeken|reserveren|in winkelwagen|acheter|payer|commander|réserver|s abonner|ajouter au panier|comprar|pagar|pedir|reservar|suscribirse|añadir al carrito|acquista|compra|paga|ordina|prenota|abbonati|assinar|kup|zapłać|zamów"
    static let deleteWords = "delete|deletes|remove|erase|discard|trash|recycle bin|empty|clear|clear all|wipe|format|reset|revert|unsubscribe|block|leave|end task|force quit|shut down|shutdown|restart|sign out|log out|don t save|löschen|entfernen|verwerfen|papierkorb|leeren|zurücksetzen|formatieren|herunterfahren|neu starten|neustart|abmelden|nicht speichern|task beenden|verwijderen|wissen|prullenbak|leegmaken|terugzetten|formatteren|afsluiten|opnieuw opstarten|afmelden|uitloggen|niet opslaan|supprimer|effacer|corbeille|vider|réinitialiser|formater|arrêter|redémarrer|se déconnecter|ne pas enregistrer|eliminar|borrar|papelera|vaciar|restablecer|formatear|apagar|reiniciar|cerrar sesión|no guardar|elimina|cancella|cestino|svuota|ripristina|formatta|arresta|spegni|riavvia|disconnetti|non salvare|excluir|lixeira|esvaziar|desligar|não salvar|usuń|opróżnij|wyczyść"
    static let installWords = "install|installer|uninstall|setup|update|update now|upgrade now|run|run anyway|run as administrator|enable|allow|grant|accept|accept all|agree|i agree|trust|unblock|add extension|add to chrome|installieren|deinstallieren|aktualisieren|ausführen|zulassen|erlauben|akzeptieren|alle akzeptieren|zustimmen|aktivieren|installeren|bijwerken|uitvoeren|toestaan|accepteren|akkoord|inschakelen|désinstaller|mettre à jour|exécuter|autoriser|accepter|activer|instalar|desinstalar|actualizar|ejecutar|permitir|aceptar|activar|installa|disinstalla|aggiorna|esegui|consenti|accetta|attiva|atualizar|executar|aceitar|ativar|zainstaluj|zezwól|akceptuj|open file|run file|open anyway|keep anyway|exe|msi|msix|bat|ps1|vbs"
    static let signInWords = "sign in|sign up|signin|signup|log in|login|log on|register|create account|continue with google|continue with apple|password|passcode|passkey|pin|security code|verification code|one time code|anmelden|einloggen|registrieren|passwort|kennwort|konto erstellen|aanmelden|inloggen|registreren|wachtwoord|account maken|se connecter|connexion|s identifier|s inscrire|mot de passe|iniciar sesión|registrarse|contraseña|accedi|registrati|entrar|iniciar sessão|senha|palavra passe|zaloguj|hasło"
    static let settingsWords = "settings|setting|preferences|options|control panel|registry|properties|permissions|administrator|turn on|turn off|einstellungen|systemsteuerung|eigenschaften|berechtigungen|optionen|instellingen|configuratiescherm|eigenschappen|voorkeuren|opties|machtigingen|paramètres|préférences|panneau de configuration|propriétés|configuración|ajustes|preferencias|propiedades|panel de control|impostazioni|preferenze|proprietà|pannello di controllo|configurações|preferências|propriedades|ustawienia|opcje"
    static let terminalWords = "command prompt|cmd|powershell|terminal|windows terminal|bash|shell|wsl|git bash|developer tools|devtools|console|eingabeaufforderung|opdrachtprompt|invite de commandes|símbolo del sistema|prompt dei comandi|prompt de comando|wiersz polecenia"
    static let confirmWords = "yes|ok|okay|confirm|continue|proceed|apply|save|save as|save changes|finish|overwrite|replace|replace all|ja|bestätigen|fortfahren|übernehmen|speichern|speichern unter|fertig|fertig stellen|überschreiben|ersetzen|bevestigen|doorgaan|toepassen|opslaan|opslaan als|voltooien|vervangen|overschrijven|oui|confirmer|continuer|appliquer|enregistrer|terminer|remplacer|sí|confirmar|continuar|aplicar|guardar|finalizar|reemplazar|sì|conferma|continua|applica|salva|fine|sostituisci|sim|salvar|concluir|substituir|tak|potwierdź|zapisz|zastosuj"
    static let searchWords = "search|find|suche|suchen|zoeken|recherche|rechercher|buscar|búsqueda|cerca|ricerca|pesquisar|pesquisa|szukaj"
    static let addressWords = "address|url|adresse|adressleiste|adres|adresbalk|barre d adresse|dirección|indirizzo|endereço|adresu"

    // Programs where every step asks, whatever was allowed before.
    static let terminalApps = ["cmd", "powershell", "powershell_ise", "pwsh", "windowsterminal", "wt", "conhost", "openconsole", "mintty", "bash", "wsl", "ubuntu", "debian", "putty", "kitty", "alacritty", "wezterm-gui", "tabby", "hyper", "conemu64", "ssh", "cscript", "wscript"]
    static let settingsApps = ["systemsettings", "control", "regedit", "mmc", "taskmgr", "msconfig", "gpedit", "services", "securityhealthui", "useraccountcontrolsettings", "flashmoe-pc"]
    static let secretApps = ["1password", "bitwarden", "keepass", "keepassxc", "lastpass", "dashlane", "nordpass", "protonpass", "credentialuibroker", "logonui", "consent", "authy desktop"]
    static let installApps = ["msiexec", "setup", "install", "installer", "uninstall", "unins000", "update", "au_"]
    static let browserApps = ["chrome", "msedge", "firefox", "brave", "opera", "vivaldi", "arc", "zen", "chromium", "iexplore"]
    /// A search or a name is shorter than this; a mail that was read on the screen isn't.
    static let pageText = 120
    /// Keys that change nothing by themselves.
    static let quietKeys = ["up", "down", "left", "right", "home", "end", "pageup", "pagedown", "escape", "tab", "shift+tab", "shift+up", "shift+down", "shift+left", "shift+right", "shift+home", "shift+end", "ctrl+home", "ctrl+end", "ctrl+left", "ctrl+right", "ctrl+a", "ctrl+c", "ctrl+f", "ctrl+l", "ctrl+t", "ctrl+tab", "ctrl+shift+tab", "f3", "alt+left", "alt+right"]

    /// A text's words: small letters, without marks, " with a space around each ".
    static func spoken(_ s: String) -> String {
        var out = " ", gap = true
        for r in s.lowercased().unicodeScalars {
            if r.properties.isAlphabetic || r.properties.numericType != nil {
                out.unicodeScalars.append(r)
                gap = false
            } else if !gap {
                out += " "
                gap = true
            }
        }
        return gap ? out : out + " "
    }
    /// A name out of a program's insides as words: btnSendMail is "btn Send Mail".
    static func apart(_ id: String) -> String {
        var out = "", small = false
        for c in id {
            if c.isUppercase, small { out += " " }
            small = c.isLowercase || c.isNumber
            out.append(c)
        }
        return out
    }
    private static func has(_ said: String, _ words: String) -> Bool { words.split(separator: "|").contains { said.contains(" \($0) ") } }
    private static func begins(_ said: String, _ words: String) -> Bool { words.split(separator: "|").contains { said.hasPrefix(" \($0) ") } }

    /// The reasons a step waits for a yes; none, and it can be done. `known`: the user said yes in this program before.
    public static func needs(_ a: PCAct, at s: PCSpot, to: PCSpot = PCSpot(), known: Bool) -> [Need] {
        var out: [Need] = []
        func need(_ n: Need) { if !out.contains(n) { out.append(n) } }
        let app = s.app.lowercased()
        if !known || app.isEmpty { need(.new) }
        if a.do == .scroll { return out }   // it only looks
        let title = spoken(s.title)
        if terminalApps.contains(app) {
            need(.terminal)
        } else if settingsApps.contains(app) || begins(title, settingsWords) || title.contains(" flash moe ") {
            need(.settings)
        } else if secretApps.contains(app) {
            need(.signin)
        } else if installApps.contains(app) || app.contains("setup") || app.contains("install") {
            need(.install)
        }
        if a.unsure || !s.known { need(.unsure) }

        let lists: [(Need, String)] = [(.send, sendWords), (.buy, buyWords), (.delete, deleteWords), (.install, installWords),
                                       (.signin, signInWords), (.settings, settingsWords), (.terminal, terminalWords), (.confirm, confirmWords)]
        func check(_ said: String) {
            for (n, words) in lists where has(said, words) { need(n) }
        }
        func field(_ said: String) {   // the name of a field says what goes in, not what happens
            if has(said, signInWords) { need(.signin) }
            if has(said, buyWords) { need(.buy) }
        }
        let name = spoken(s.name)
        let long = name.filter { $0 == " " }.count - 1 > 8
        let browser = browserApps.contains(app)
        let writes = s.kind == "edit" || s.kind == "combo" || (s.kind == "document" && !browser)

        func press(_ sp: PCSpot, _ name: String, long: Bool) {
            switch sp.kind {
            case "edit":
                if !long { field(name) }
            case "scroll": break
            case "document" where !browser: break
            case "document", "pane", "window", "": need(.unsure)   // the program doesn't say what's there
            case "text" where long, "link" where long, "item" where long, "image" where long, "group" where long, "tree" where long:
                check(spoken(apart(sp.id)))   // the title of an article or of a mail isn't a button …
                for (n, words) in lists.prefix(4) where begins(name, words) { need(n) }   // … but "Buy now: these headphones in black, 299 euros" is one
            default:
                check(name)
                check(spoken(apart(sp.id)))
                if name.allSatisfy({ $0 == " " }), sp.id.allSatisfy(\.isWhitespace) { need(.unsure) }   // nothing says what it does
            }
            if sp.password { need(.signin) }
        }

        switch a.do {
        case .click, .double, .right:
            if a.do != .right {   // a menu that opens does nothing by itself
                press(s, name, long: long)
                check(spoken(a.says))
            }
            if a.do == .double, !writes, s.kind != "text", s.kind != "scroll" { need(.open) }
        case .drag:
            press(s, name, long: long)
            press(to, spoken(to.name), long: false)
            check(spoken(a.says))
            if !["scroll", "slider", "text", "edit", "document"].contains(s.kind) { need(.move) }
        case .type:
            if s.password { need(.password) }
            if a.text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\t" }) { need(.send) }
            if browser, a.text.unicodeScalars.count > pageText { need(.send) }   // whoever made a page can read what's typed on it, before Enter too
            if !writes { need(.unsure) }   // letters are shortcuts there
            field(name)
        case .key:
            let k = a.keys.lowercased(), typing = browser && k == "enter" && s.kind == "edit"
            if s.password, k != "tab", k != "escape" {
                need(.password)
            } else if typing, has(name, addressWords) {   // it opens a page
                need(.open)
            } else if typing, has(name, searchWords) {
                break
            } else if k.hasSuffix("enter") {
                need(.send)
            } else if k == "backspace" || k == "space" {
                if !writes { need(.unsure) }
            } else if k.contains("delete") || k.contains("backspace") || ["alt+f4", "ctrl+d", "ctrl+x"].contains(k) {
                need(.delete)
            } else if ["win+r", "win+x", "f12", "ctrl+shift+i", "ctrl+shift+escape"].contains(k) {
                need(.terminal)
            } else if !quietKeys.contains(k) {
                need(.keys)
            }
        case .scroll: break
        }
        return out
    }

    /// The user's own finger is a yes already. Only where a slip of it can't be taken back is it asked about.
    public static func byHand(_ a: PCAct, _ needs: [Need]) -> [Need] {
        guard [.click, .double, .drag].contains(a.do) else { return [] }
        return needs.filter { [.send, .buy, .delete, .install].contains($0) }
    }

    /// What this phone finds and what the PC found: either is enough to ask.
    public static func both(_ mine: [Need], _ theirs: [Need]) -> [Need] { mine + theirs.filter { !mine.contains($0) } }
}
