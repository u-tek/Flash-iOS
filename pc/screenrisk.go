package main

import (
	"slices"
	"strings"
	"unicode"
)

// Which steps on this screen wait for the owner's yes. The phone decides it too (HubKit:
// PCRisk), before it asks; this is looked at again here, with what is really under the mouse and
// under the keyboard, so neither the model nor what's written on the screen can talk its way past.
// The two lists of words are the same: a test compares them.

// Act is one thing done with the mouse or the keyboard. Places are parts of the screen, 0 to 1.
type Act struct {
	Do     string  `json:"do"` // click, double, right, drag, scroll, type or key
	Screen int     `json:"screen,omitempty"`
	X      float64 `json:"x"`
	Y      float64 `json:"y"`
	X2     float64 `json:"x2,omitempty"`
	Y2     float64 `json:"y2,omitempty"`
	By     int     `json:"by,omitempty"` // scroll: notches, down is more than 0
	Text   string  `json:"text,omitempty"`
	Keys   string  `json:"keys,omitempty"`   // ctrl+c
	Says   string  `json:"says,omitempty"`   // what it's for, in the model's words
	Unsure bool    `json:"unsure,omitempty"` // the model says so itself
}

// Spot is what's under the mouse, or what has the keyboard.
type Spot struct {
	App      string `json:"app"`   // the program's file, without .exe
	Title    string `json:"title"` // of its window
	Name     string `json:"name"`  // of the button, the field
	ID       string `json:"id,omitempty"`
	Kind     string `json:"kind"` // button, link, edit …
	Password bool   `json:"password,omitempty"`
	Known    bool   `json:"known"` // it could be looked at
	hwnd     uintptr
}

// Why a step asks.
const (
	needSend     = "send"
	needBuy      = "buy"
	needDelete   = "delete"
	needInstall  = "install"
	needSignIn   = "signin"
	needSettings = "settings"
	needTerminal = "terminal"
	needPassword = "password"
	needConfirm  = "confirm"
	needOpen     = "open"
	needMove     = "move"
	needKeys     = "keys"
	needUnsure   = "unsure"
	needNew      = "new" // the first step in this program
)

// Words on what's pressed, in the languages Windows is likely to be in. Each is a word or a few
// words in a row, in small letters without marks.
const (
	sendWords     = `send|sends|sending|submit|post|publish|share|reply|reply all|forward|tweet|repost|comment|upload|invite|call|dial|broadcast|go live|merge|push|commit|deploy|senden|absenden|teilen|veröffentlichen|antworten|allen antworten|weiterleiten|hochladen|anrufen|einladen|verzenden|versturen|verstuur|delen|plaatsen|beantwoorden|doorsturen|uploaden|bellen|uitnodigen|envoyer|partager|publier|répondre|transférer|appeler|inviter|téléverser|enviar|compartir|publicar|responder|reenviar|llamar|invitar|subir|invia|condividi|pubblica|rispondi|inoltra|chiama|invita|carica|partilhar|compartilhar|encaminhar|ligar|convidar|carregar|wyślij|udostępnij|opublikuj|odpowiedz`
	buyWords      = `buy|buy now|pay|pay now|payment|purchase|order|place order|checkout|check out|subscribe|donate|bid|book|book now|reserve|add to cart|add to basket|upgrade|card number|credit card|cvv|cvc|iban|kaufen|jetzt kaufen|bezahlen|zahlen|bestellen|spenden|abonnieren|buchen|reservieren|in den warenkorb|kopen|betalen|afrekenen|doneren|abonneren|boeken|reserveren|in winkelwagen|acheter|payer|commander|réserver|s abonner|ajouter au panier|comprar|pagar|pedir|reservar|suscribirse|añadir al carrito|acquista|compra|paga|ordina|prenota|abbonati|assinar|kup|zapłać|zamów`
	deleteWords   = `delete|deletes|remove|erase|discard|trash|recycle bin|empty|clear|clear all|wipe|format|reset|revert|unsubscribe|block|leave|end task|force quit|shut down|shutdown|restart|sign out|log out|don t save|löschen|entfernen|verwerfen|papierkorb|leeren|zurücksetzen|formatieren|herunterfahren|neu starten|neustart|abmelden|nicht speichern|task beenden|verwijderen|wissen|prullenbak|leegmaken|terugzetten|formatteren|afsluiten|opnieuw opstarten|afmelden|uitloggen|niet opslaan|supprimer|effacer|corbeille|vider|réinitialiser|formater|arrêter|redémarrer|se déconnecter|ne pas enregistrer|eliminar|borrar|papelera|vaciar|restablecer|formatear|apagar|reiniciar|cerrar sesión|no guardar|elimina|cancella|cestino|svuota|ripristina|formatta|arresta|spegni|riavvia|disconnetti|non salvare|excluir|lixeira|esvaziar|desligar|não salvar|usuń|opróżnij|wyczyść`
	installWords  = `install|installer|uninstall|setup|update|update now|upgrade now|run|run anyway|run as administrator|enable|allow|grant|accept|accept all|agree|i agree|trust|unblock|add extension|add to chrome|installieren|deinstallieren|aktualisieren|ausführen|zulassen|erlauben|akzeptieren|alle akzeptieren|zustimmen|aktivieren|installeren|bijwerken|uitvoeren|toestaan|accepteren|akkoord|inschakelen|désinstaller|mettre à jour|exécuter|autoriser|accepter|activer|instalar|desinstalar|actualizar|ejecutar|permitir|aceptar|activar|installa|disinstalla|aggiorna|esegui|consenti|accetta|attiva|atualizar|executar|aceitar|ativar|zainstaluj|zezwól|akceptuj|open file|run file|open anyway|keep anyway|exe|msi|msix|bat|ps1|vbs`
	signInWords   = `sign in|sign up|signin|signup|log in|login|log on|register|create account|continue with google|continue with apple|password|passcode|passkey|pin|security code|verification code|one time code|anmelden|einloggen|registrieren|passwort|kennwort|konto erstellen|aanmelden|inloggen|registreren|wachtwoord|account maken|se connecter|connexion|s identifier|s inscrire|mot de passe|iniciar sesión|registrarse|contraseña|accedi|registrati|entrar|iniciar sessão|senha|palavra passe|zaloguj|hasło`
	settingsWords = `settings|setting|preferences|options|control panel|registry|properties|permissions|administrator|turn on|turn off|einstellungen|systemsteuerung|eigenschaften|berechtigungen|optionen|instellingen|configuratiescherm|eigenschappen|voorkeuren|opties|machtigingen|paramètres|préférences|panneau de configuration|propriétés|configuración|ajustes|preferencias|propiedades|panel de control|impostazioni|preferenze|proprietà|pannello di controllo|configurações|preferências|propriedades|ustawienia|opcje`
	terminalWords = `command prompt|cmd|powershell|terminal|windows terminal|bash|shell|wsl|git bash|developer tools|devtools|console|eingabeaufforderung|opdrachtprompt|invite de commandes|símbolo del sistema|prompt dei comandi|prompt de comando|wiersz polecenia`
	confirmWords  = `yes|ok|okay|confirm|continue|proceed|apply|save|save as|save changes|finish|overwrite|replace|replace all|ja|bestätigen|fortfahren|übernehmen|speichern|speichern unter|fertig|fertig stellen|überschreiben|ersetzen|bevestigen|doorgaan|toepassen|opslaan|opslaan als|voltooien|vervangen|overschrijven|oui|confirmer|continuer|appliquer|enregistrer|terminer|remplacer|sí|confirmar|continuar|aplicar|guardar|finalizar|reemplazar|sì|conferma|continua|applica|salva|fine|sostituisci|sim|salvar|concluir|substituir|tak|potwierdź|zapisz|zastosuj`
	searchWords   = `search|find|suche|suchen|zoeken|recherche|rechercher|buscar|búsqueda|cerca|ricerca|pesquisar|pesquisa|szukaj`
	addressWords  = `address|url|adresse|adressleiste|adres|adresbalk|barre d adresse|dirección|indirizzo|endereço|adresu`
)

// Programs where every step asks, whatever was allowed before.
var (
	terminalApps = []string{"cmd", "powershell", "powershell_ise", "pwsh", "windowsterminal", "wt", "conhost", "openconsole", "mintty", "bash", "wsl", "ubuntu", "debian", "putty", "kitty", "alacritty", "wezterm-gui", "tabby", "hyper", "conemu64", "ssh", "cscript", "wscript"}
	settingsApps = []string{"systemsettings", "control", "regedit", "mmc", "taskmgr", "msconfig", "gpedit", "services", "securityhealthui", "useraccountcontrolsettings", "flashmoe-pc"}
	secretApps   = []string{"1password", "bitwarden", "keepass", "keepassxc", "lastpass", "dashlane", "nordpass", "protonpass", "credentialuibroker", "logonui", "consent", "authy desktop"}
	installApps  = []string{"msiexec", "setup", "install", "installer", "uninstall", "unins000", "update", "au_"}
	browserApps  = []string{"chrome", "msedge", "firefox", "brave", "opera", "vivaldi", "arc", "zen", "chromium", "iexplore"}
)

// a search or a name is shorter than this; a mail that was read on the screen isn't
const pageText = 120

// keys that change nothing by themselves
var quietKeys = []string{"up", "down", "left", "right", "home", "end", "pageup", "pagedown", "escape", "tab", "shift+tab",
	"shift+up", "shift+down", "shift+left", "shift+right", "shift+home", "shift+end", "ctrl+home", "ctrl+end", "ctrl+left", "ctrl+right",
	"ctrl+a", "ctrl+c", "ctrl+f", "ctrl+l", "ctrl+t", "ctrl+tab", "ctrl+shift+tab", "f3", "alt+left", "alt+right"}

// spoken cuts a text into its words: small letters, without marks, " with a space around each ".
func spoken(s string) string {
	var b strings.Builder
	b.WriteByte(' ')
	gap := true
	for _, r := range strings.ToLower(s) {
		if unicode.IsLetter(r) || unicode.IsNumber(r) {
			b.WriteRune(r)
			gap = false
		} else if !gap {
			b.WriteByte(' ')
			gap = true
		}
	}
	if !gap {
		b.WriteByte(' ')
	}
	return b.String()
}

// apart writes a name out of a program's insides as words: btnSendMail is "btn Send Mail".
func apart(id string) string {
	var b strings.Builder
	was := false
	for _, r := range id {
		if unicode.IsUpper(r) && was {
			b.WriteByte(' ')
		}
		was = unicode.IsLower(r) || unicode.IsNumber(r)
		b.WriteRune(r)
	}
	return b.String()
}

// webPlace: a web page, in a browser or in a program that's made of one. An empty place on it is
// called a document, like the text in Word, but it doesn't say what a click there does.
func webPlace(framework, class string) bool {
	return framework == "Chrome" || framework == "Gecko" || framework == "InternetExplorer" || strings.HasPrefix(class, "Chrome_")
}

func has(said, words string) bool {
	for _, w := range strings.Split(words, "|") {
		if strings.Contains(said, " "+w+" ") {
			return true
		}
	}
	return false
}

func begins(said, words string) bool {
	for _, w := range strings.Split(words, "|") {
		if strings.HasPrefix(said, " "+w+" ") {
			return true
		}
	}
	return false
}

// risks are the reasons a step has to wait for a yes; none, and it can be done.
func risks(a Act, s, to Spot, known bool) []string {
	var out []string
	need := func(n string) {
		if !slices.Contains(out, n) {
			out = append(out, n)
		}
	}
	// where it is
	app := strings.ToLower(s.App)
	if !known || app == "" {
		need(needNew)
	}
	if a.Do == "scroll" { // it only looks
		return out
	}
	title := spoken(s.Title)
	switch {
	case slices.Contains(terminalApps, app):
		need(needTerminal)
	case slices.Contains(settingsApps, app), begins(title, settingsWords), strings.Contains(title, " flash moe "):
		need(needSettings)
	case slices.Contains(secretApps, app):
		need(needSignIn)
	case slices.Contains(installApps, app), strings.Contains(app, "setup"), strings.Contains(app, "install"):
		need(needInstall)
	}
	if a.Unsure || !s.Known {
		need(needUnsure)
	}
	lists := []struct{ need, words string }{
		{needSend, sendWords}, {needBuy, buyWords}, {needDelete, deleteWords}, {needInstall, installWords}, {needSignIn, signInWords},
		{needSettings, settingsWords}, {needTerminal, terminalWords}, {needConfirm, confirmWords},
	}
	check := func(said string) {
		for _, l := range lists {
			if has(said, l.words) {
				need(l.need)
			}
		}
	}
	field := func(said string) { // the name of a field says what goes in, not what happens
		if has(said, signInWords) {
			need(needSignIn)
		}
		if has(said, buyWords) {
			need(needBuy)
		}
	}
	name := spoken(s.Name)
	long := strings.Count(name, " ")-1 > 8
	browser := slices.Contains(browserApps, app)
	writes := s.Kind == "edit" || s.Kind == "combo" || s.Kind == "document" && !browser
	press := func(sp Spot, name string, long bool) {
		switch {
		case sp.Kind == "edit":
			if !long {
				field(name)
			}
		case sp.Kind == "scroll", sp.Kind == "document" && !browser:
		case sp.Kind == "document", sp.Kind == "pane", sp.Kind == "window", sp.Kind == "":
			need(needUnsure) // the program doesn't say what's there
		case sp.Kind == "text" && long, sp.Kind == "link" && long, sp.Kind == "item" && long, sp.Kind == "image" && long, sp.Kind == "group" && long, sp.Kind == "tree" && long:
			check(spoken(apart(sp.ID))) // the title of an article or of a mail isn't a button …
			for _, l := range lists[:4] {
				if begins(name, l.words) { // … but "Buy now: these headphones in black, 299 euros" is one
					need(l.need)
				}
			}
		default:
			check(name)
			check(spoken(apart(sp.ID)))
			if strings.TrimSpace(name) == "" && strings.TrimSpace(sp.ID) == "" {
				need(needUnsure) // nothing says what it does
			}
		}
		if sp.Password {
			need(needSignIn)
		}
	}
	switch a.Do {
	case "click", "double", "right":
		if a.Do != "right" { // a menu that opens does nothing by itself
			press(s, name, long)
			check(spoken(a.Says))
		}
		if a.Do == "double" && !writes && s.Kind != "text" && s.Kind != "scroll" {
			need(needOpen)
		}
	case "drag":
		press(s, name, long)
		press(to, spoken(to.Name), false)
		check(spoken(a.Says))
		if !slices.Contains([]string{"scroll", "slider", "text", "edit", "document"}, s.Kind) {
			need(needMove)
		}
	case "type":
		if s.Password {
			need(needPassword)
		}
		if strings.ContainsAny(a.Text, "\n\r\t") {
			need(needSend)
		}
		if browser && len([]rune(a.Text)) > pageText { // whoever made a page can read what's typed on it, before Enter too
			need(needSend)
		}
		if !writes { // letters are shortcuts there
			need(needUnsure)
		}
		field(name)
	case "key":
		k := strings.ToLower(a.Keys)
		switch {
		case s.Password && k != "tab" && k != "escape":
			need(needPassword)
		case browser && k == "enter" && s.Kind == "edit" && has(name, addressWords): // it opens a page
			need(needOpen)
		case browser && k == "enter" && s.Kind == "edit" && has(name, searchWords):
		case strings.HasSuffix(k, "enter"):
			need(needSend)
		case k == "backspace", k == "space":
			if !writes {
				need(needUnsure)
			}
		case strings.Contains(k, "delete"), strings.Contains(k, "backspace"), k == "alt+f4", k == "ctrl+d", k == "ctrl+x":
			need(needDelete)
		case k == "win+r", k == "win+x", k == "f12", k == "ctrl+shift+i", k == "ctrl+shift+escape":
			need(needTerminal)
		case !slices.Contains(quietKeys, k):
			need(needKeys)
		}
	default:
		need(needUnsure)
	}
	return out
}
