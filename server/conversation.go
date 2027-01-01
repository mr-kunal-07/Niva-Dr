package main

import (
	"net/http"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf16"
)

func textUnits(s string) int {
	n := 0
	for _, r := range s {
		n += utf16.RuneLen(r)
	}
	return n
}

// The transcript is deliberately not a visit field. This handler never writes
// it to a database or log. Only an approved, consented request can leave Niva.
// The doctor decides which sections
// become part of the visit using the normal draft and save endpoints.
type conversationDraft struct {
	Provider  string   `json:"provider"`
	Complaint string   `json:"complaint"`
	Notes     string   `json:"notes"`
	Advice    string   `json:"advice"`
	Medicines []string `json:"medicines"`
	Warnings  []string `json:"warnings"`
}

func (a *app) consultationAssistant(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodGet || r.Method == http.MethodHead {
		reply(w, 200, map[string]any{"enabled": true, "provider": a.reports.name(), "external": a.reports != nil})
		return
	}
	var in struct {
		Transcript    string `json:"transcript"`
		Consent       bool   `json:"consent"`
		GeminiConsent bool   `json:"geminiConsent"`
	}
	if !readJSONLimit(w, r, &in, 192<<10) {
		return
	}
	if !in.Consent {
		problem(w, 400, "Confirm permission to process this conversation.")
		return
	}
	if !cleanRecordText(32000, &in.Transcript) || textUnits(in.Transcript) > 32000 || strings.IndexFunc(in.Transcript, unicode.IsLetter) < 0 {
		problem(w, 400, "Enter a transcript with up to 32,000 characters.")
		return
	}
	// Stale clients and changed provider settings must never silently send a transcript.
	if in.GeminiConsent != (a.reports != nil) {
		problem(w, 409, "Reopen the recorder to check the report service and confirm permission.")
		return
	}
	if a.reports == nil {
		reply(w, 200, formatConversation(in.Transcript))
		return
	}
	draft, err := a.reports.generate(r.Context(), in.Transcript)
	if err != nil {
		problem(w, 502, "Gemini could not produce a verified report. Retry or fill the template manually.")
		return
	}
	reply(w, 200, draft)
}

var (
	// Trim only a present-tense lead-in before an explicit symptom. Keep
	// negation, time, uncertainty and family history in the original words.
	presentation = regexp.MustCompile(`(?i)^(?:i have(?: had)?|i've had|i am having|i am suffering from|i'm having|i am experiencing|patient (?:complains of|has)|complaint[s]? of) (?:a |an )?`)
	logistics    = regexp.MustCompile(`(?i)^(?:what (?:is|was) (?:your name|your phone number|the (?:bill|fee|charge|problem))|how much (?:is it|do i owe|is the (?:fee|bill))|can i pay (?:by|using) (?:upi|card|cash)|please (?:pay (?:at (?:the )?(?:reception|counter)|the bill)|wait outside)|have a nice day|you.re welcome|see you (?:later|soon)|anything else|yes (?:doctor|sir)|all right|thank you so much)[.,!? ]*$`)
	schedule     = regexp.MustCompile(`(?i)\b(?:twice|thrice|once (?:a day|daily)|at bedtime|every \w+ hours?|after (?:meals|food)|before (?:meals|food))\b`)
	namedForm    = regexp.MustCompile(`(?i)^(?:tablet|tab\.?|capsule|cap\.?|syrup|cream|ointment|inhaler|drops?)\s+\S`)
	speakerCue   = regexp.MustCompile(`(?i)(?:^|[ \t]+)(doctor|dr\.?|patient|clinician|pt\.?|डॉक्टर|मरीज|मरीज़)[ \t]*[:：]`)
	greeting     = regexp.MustCompile(`(?i)^(?:(?:uh+|um+|hmm+|er+|hello|hi|hey|good (?:morning|afternoon|evening)|thank you|thanks|namaste|okay|ok|नमस्ते|धन्यवाद)(?: (?:doctor|doc|sir|ma'am|madam|डॉक्टर))?[,!.\s]+)+`)
	filler       = regexp.MustCompile(`(?i)^(?:thank you(?: very much)?|thanks|how are you(?: today)?|goodbye|bye|please (?:come in|sit down|take a seat)|have a seat|take care|see you|welcome|आप कैसे हैं|बैठिए|(?:what|how) (?:brings you here|can i help you)(?: today)?)[.,!? ]*$`)
	// TinyASR does not guarantee punctuation. Separate strong transitions only.
	// Do not split on the word "take" in "do not take" or "I used to take".
	transition = regexp.MustCompile(`(?i)\s+((?:i (?:am prescribing|will prescribe|recommend that you)|i'm prescribing|i'll prescribe|please (?:take|drink|return|come back|avoid|follow up)|you should (?:take|drink|return|avoid)|follow up (?:in|after|on)|come back (?:in|after|on)|reason for visit|clinical notes|my symptoms are)\b)`)
	// Keep a qualifying clause attached to any apparent instruction that follows it.
	qualifier   = regexp.MustCompile(`(?i)\b(?:if|unless|provided|only|when|whether|could|may|might|rather|until|perhaps|said|says|asked|suggested|told|wrote|last time|used to|remember|previously|never|don['’]t|not|allerg\w*|history)\b|अगर|यदि|बोला|कहा|नहीं|मत `)
	doseCue     = regexp.MustCompile(`(?i)(?:\b(?:tablets?|tabs?|capsules?|caps?|syrup|syp|inj|injection|drops?|ointment|cream|inhaler|medication|medicine|medicines|dose|milligrams?|millilit(?:er|re)s?|units?|pills?|sachets?|prescrib\w*)\b|(?:\d|\b)(?:mg|mcg|ml|grams?)\b|गोली|दवा|टैबलेट|मिलीग्राम|कैप्सूल|सिरप|एमजी)`)
	historyCue  = regexp.MustCompile(`(?i)\b(?:allerg\w*|reaction|intoleran\w*|already|usually|currently|previous\w*|earlier|tried|took|taking|given|prescribed|another doctor|said|told|says|asked|wrote|was told|telling me|last (?:time|week|month|year)|was (?:on|using)|used to|my (?:medicine|medication|mother|father)|i (?:use|take|had|have|want|need)|history|reports?|reported)\b|एलर्जी|ले रहा|ले रही|पहले|ली थी|ली है`)
	ambiguity   = regexp.MustCompile(`(?i)\b(?:why|when|where|what|which|did|are you|have you|do you|can you|should we|not|no|never|avoid|deny|denies|denied|stopped|stop|discontinue|hold|without|if|unless|until|whether|or|might|should i|could|maybe|possibly|consider|can i|unclear|unsure|instead|cancel|wrong|don't|cannot|can't|didn't|won't|would|question|ignore)\b|[?]|नहीं|मत |बंद|अगर|यदि|शायद|न करें|न लें`)
	reversal    = regexp.MustCompile(`(?i)\b(?:correction|actually|scratch that|sorry i|not that|cancel that|wrong one|instead|i meant|i mean|cancel|replace|discontinue|withdraw|wrong (?:dose|medicine)|change (?:the|that|it)|ignore (?:the|that|my)|(?:do not|don't|never)\s+(?:take|start|give)|stop (?:it|that|taking|the))\b|बंद करें|मत लें|की जगह`)
	directive   = regexp.MustCompile(`(?i)^(?:and |then )?(?:please |kindly |you (?:should|must|can) )?(?:take|start|apply|use|continue|give|inject|instil[l]?|inhale|i(?: am|'m) prescribing|i(?: will|'ll) prescribe|i prescribe|i recommend that you take|i advise you to take|prescription|rx|treatment|medicines?)\b|लीजिए|लें|लगाएं|शुरू करें`)
	symptoms    = regexp.MustCompile(`(?i)\b(?:complaints?|reason for visit|symptoms?|presenting|came (?:in |here )?for|suffering|feeling|feel|pain(?:ful)?|aches?|headache|stomachache|cough\w*|cold|fever\w*|sore|throat|nausea|diarrh\w*|loose motions|constipat\w*|vomit\w*|dizz\w*|breath\w*|tired|weak\w*|burning|itch\w*|swell\w*|rash|chills?|bleeding|injur\w*|fatigue|discomfort|congestion|sneez\w*|trouble|bukhar|khansi|dard)\b|बुखार|खांसी|खाँसी|दर्द|जुकाम|उल्टी|चक्कर|कमजोरी|जलन|तकलीफ|शिकायत`)
	instruction = regexp.MustCompile(`(?i)^(?:and |also )?(?:please |kindly |you (?:should|must|can) |i (?:advise|recommend) (?:you to )?)?(?:advice|precautions?|avoid|drink|rest|take rest|take plenty|stay hydrated|keep|exercise|walk|eat|limit|monitor|check|do not|don't|return|come back|follow[- ]?up|review|visit again|seek|go to|call|consult|have (?:plenty|more)|get (?:a|some|plenty))\b|आराम करें|पानी पि|पानी पी|फिर आएं|परहेज`)
	unfinished  = regexp.MustCompile(`(?i)^(?:once|twice|thrice|daily|every|for \d+|at night|after (?:meals|breakfast|lunch|dinner|food)|before (?:meals|breakfast|lunch|dinner|food)|one in the|[0-9]+[-./])\b|दिन में|खाने के`)
)

// Keep punctuation inside decimal strengths and common abbreviations intact.
// Never turn a number, frequency or duration into a different unit or number.
func conversationLines(src string) []string {
	lines := []string{}
	for _, raw := range strings.Split(strings.ReplaceAll(src, "\r", "\n"), "\n") {
		raw = speakerCue.ReplaceAllString(raw, "\n$1: ")
		for _, part := range strings.Split(raw, "\n") {
			part = strings.TrimSpace(part)
			if part == "" {
				continue
			}
			role := ""
			if m := speakerCue.FindStringSubmatchIndex(part); m != nil && m[0] == 0 {
				role = part[m[2]:m[3]] + ": "
				part = part[m[1]:]
			}
			if !qualifier.MatchString(part) {
				part = transition.ReplaceAllString(part, "\n$1")
			}
			start := 0
			for i, r := range part {
				if !strings.ContainsRune(".?!;।\n", r) {
					continue
				}
				if r == '.' {
					if i+1 < len(part) && part[i+1] != ' ' && part[i+1] != '\t' && part[i+1] != '\n' {
						continue
					}
					end := strings.ToLower(part[max(start, i-4):i])
					if strings.HasSuffix(end, "dr") || strings.HasSuffix(end, "tab") || strings.HasSuffix(end, "cap") || strings.HasSuffix(end, "inj") || strings.HasSuffix(end, "syp") {
						continue
					}
				}
				end := i + len(string(r))
				if text := strings.TrimSpace(part[start:end]); text != "" {
					lines = append(lines, role+text)
				}
				start = end
			}
			if text := strings.TrimSpace(part[start:]); text != "" {
				lines = append(lines, role+text)
			}
		}
	}
	return lines
}

func formatConversation(src string) conversationDraft {
	return buildReport(src, conversationLines(src), nil)
}
func buildReport(src string, lines []string, sections []string) conversationDraft {
	d := conversationDraft{Provider: clinicProvider, Medicines: []string{}, Warnings: []string{}}
	if sections != nil {
		d.Provider = geminiProvider
	}
	warnings := map[string]bool{}
	warn := func(msg string) {
		if !warnings[msg] {
			warnings[msg] = true
			d.Warnings = append(d.Warnings, msg)
		}
	}
	add := func(dst *string, line, join string) {
		val := line
		if *dst != "" {
			val = *dst + join + line
		}
		if textUnits(val) > 4000 {
			warn("Some lines did not fit. Compare every section with the transcript.")
			return
		}
		*dst = val
	}
	revised := reversal.MatchString(strings.ReplaceAll(src, "’", "'"))
	if revised {
		warn("Possible change or cancellation. Confirm the final plan from the transcript. Medicine instructions were held for review.")
	}
	seen := map[string]bool{}
	rxLength := 0
	for i, raw := range lines {
		section := ""
		if sections != nil {
			section = sections[i]
		}
		patient, doctor := false, false
		if match := speakerCue.FindStringSubmatch(raw); match != nil {
			switch strings.ToLower(match[1]) {
			case "patient", "pt", "pt.", "मरीज", "मरीज़":
				patient = true
			default:
				doctor = true
			}
			raw = strings.TrimSpace(raw[len(match[0]):])
		}
		line := strings.TrimSpace(greeting.ReplaceAllString(strings.Join(strings.Fields(raw), " ")+" ", ""))
		if line == "" || filler.MatchString(line) || logistics.MatchString(line) || strings.IndexFunc(line, func(r rune) bool { return unicode.IsLetter(r) || unicode.IsDigit(r) }) < 0 {
			continue
		}
		key := strings.ReplaceAll(strings.ToLower(line), "’", "'")
		identity := key
		if patient {
			identity = "patient:" + key
		}
		if seen[identity] {
			continue
		}
		seen[identity] = true
		allergy := strings.Contains(key, "allerg") || strings.Contains(key, "एलर्जी")
		if allergy {
			warn("Allergy mentioned. Check the patient’s allergies against every medicine.")
		}
		// Patient recollections, negatives, questions and corrections must not
		// become directions on the patient-facing sheet.
		drug := doseCue.MatchString(key) || (directive.MatchString(key) && schedule.MatchString(key) && !instruction.MatchString(key))
		mixed := !doctor && !patient
		question := strings.Contains(key, "?")
		switch {
		case allergy:
			add(&d.Notes, line, "\n")
		case drug:
			if (sections == nil || section == "medicines") && !patient && !revised && !historyCue.MatchString(key) && !ambiguity.MatchString(key) &&
				(directive.MatchString(key) || doctor && namedForm.MatchString(key)) {
				n := textUnits(line) + 1
				if rxLength+n <= 4001 {
					d.Medicines = append(d.Medicines, line)
					rxLength += n
					if !schedule.MatchString(key) && !strings.Contains(key, "daily") {
						warn("Verify dose, timing and duration. Missing instructions are never filled in automatically.")
					}
					if mixed {
						warn("Speaker unknown. Keep only instructions you gave, never a patient’s request or past medicine.")
					}
					continue
				}
				warn("Medicine instructions exceed the field limit. Review the transcript.")
			}
			warn("Some medicine references remain in private notes. Verify history, instructions and any changes.")
			add(&d.Notes, line, "\n")
		case unfinished.MatchString(key):
			warn("A possible dose or timing was heard separately. Check it against the medicine before applying.")
			add(&d.Notes, line, "\n")
		case !patient && !question && !revised && !historyCue.MatchString(key) && instruction.MatchString(key):
			if sections == nil || section == "advice" {
				add(&d.Advice, line, "\n")
			} else {
				warn("Check possible instructions in private notes against the transcript.")
				add(&d.Notes, line, "\n")
			}
		case section == "medicines" || section == "advice":
			warn("Some directions could not be verified. Review them in private notes.")
			add(&d.Notes, line, "\n")
		case section == "irrelevant" && !symptoms.MatchString(key) && !historyCue.MatchString(key) && !ambiguity.MatchString(key):
			continue
		case !doctor && !question && (sections == nil && symptoms.MatchString(key) || section == "complaint" && !instruction.MatchString(key)):
			symptom := presentation.ReplaceAllString(line, "")
			if loc := symptoms.FindStringIndex(symptom); loc != nil && loc[0] == 0 {
				words := []rune(symptom)
				words[0] = unicode.ToUpper(words[0])
				line = string(words)
			}
			add(&d.Complaint, line, " ")
		default:
			add(&d.Notes, line, "\n")
		}
	}
	if d.Complaint == "" {
		warn("Check the reason for visit. It was not clear in the transcript.")
	}
	if len(d.Medicines) == 0 {
		warn("No clear new medicine instructions. Enter any intended treatment yourself.")
	}
	return d
}
