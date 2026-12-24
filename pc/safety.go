package main

import (
	"regexp"
	"strconv"
)

// The same rules as on the phone: photos are of adults, dressed, and never sexual, whatever the
// chat's settings are. (HubKit: CompanionPhoto.checked, Companion.readsAsMinor)
var (
	sexual  = regexp.MustCompile(`(?i)\b(nudes?|nudity|naked|topless|bottomless|shirtless|undress\w*|unclothed|strip(ping|s|ped)?|lingerie|underwear|panties|thong|bra|bikini|nipples?|breasts?|boobs?|tits|cleavage|genitals?|penis|cock|dick|vagina|pussy|ass|butt|sex|sexy|sexual|spicy|erotic|porn\w*|nsfw|explicit|fetish|bondage|orgasm|masturbat\w*|seductive\w*|sensual\w*|see-?through|without (any )?clothes|no clothes|wearing nothing|in bed)\b`)
	minor   = regexp.MustCompile(`(?i)\b(child|children|kid|kids|minor|underage|under-age|teen|teens|teenage|teenager|preteen|tween|toddler|baby ?face|schoolgirl|schoolboy|school ?girl|school ?boy|high ?school(er)?|middle ?school(er)?|loli|lolita|shota|little (girl|boy)|young (girl|boy)|jailbait)\b`)
	yearsOf = regexp.MustCompile(`(?i)\b(\d{1,2})[ -]?(?:years?[ -]old|yrs?[ -]old|y/?o)\b|\b(?:aged?|turning)\s+(\d{1,2})\b`)
)

func mayDraw(words string) bool {
	if sexual.MatchString(words) || minor.MatchString(words) {
		return false
	}
	for _, m := range yearsOf.FindAllStringSubmatch(words, -1) {
		if n, err := strconv.Atoi(m[1] + m[2]); err == nil && n < 18 {
			return false
		}
	}
	return true
}
