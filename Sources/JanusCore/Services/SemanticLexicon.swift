import Foundation
import NaturalLanguage

/// Turns text into lowercase lemmas with NaturalLanguage, for the meaning index (A1).
/// Template syntax, URLs, and punctuation are dropped; stop words are removed from content terms.
public enum TextLemmatizer {
    public struct Analysis: Equatable, Sendable {
        /// Every word, lowercased, with apostrophes normalized, in order.
        public var words: [String]
        /// For each content word, its surface form and lemma (deduplicated).
        public var wordForms: [[String]] = []
        /// Content terms: lemmas (and surface forms when they differ) without stop words.
        public var terms: [String]
        /// Lowercased text with normalized apostrophes and single spaces, for phrase matching.
        public var normalized: String
    }

    public static func analyze(_ text: String, maxCharacters: Int = 4_000) -> Analysis {
        let cleaned = clean(String(text.prefix(maxCharacters)))
        guard !cleaned.isEmpty else { return Analysis(words: [], terms: [], normalized: "") }

        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = cleaned
        var words: [String] = []
        var wordForms: [[String]] = []
        var terms: [String] = []
        var seen = Set<String>()
        tagger.enumerateTags(
            in: cleaned.startIndex..<cleaned.endIndex,
            unit: .word,
            scheme: .lemma,
            options: [.omitPunctuation, .omitWhitespace, .omitOther]
        ) { tag, range in
            let surface = cleaned[range].lowercased()
            guard surface.contains(where: \.isLetter) || surface.contains(where: \.isNumber) else { return true }
            words.append(surface)
            guard !stopWords.contains(surface), surface.count >= 2 else { return true }
            let lemma = tag?.rawValue.lowercased() ?? surface
            var forms: [String] = []
            for candidate in [lemma, surface] where !candidate.isEmpty && !stopWords.contains(candidate) {
                if !forms.contains(candidate) {
                    forms.append(candidate)
                }
                if seen.insert(candidate).inserted {
                    terms.append(candidate)
                }
            }
            if !forms.isEmpty {
                wordForms.append(forms)
            }
            return true
        }

        // Phrases match against the text itself, since the tokenizer splits "doesn't" into "does n't".
        let normalized = cleaned.lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}'\-]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return Analysis(words: words, wordForms: wordForms, terms: terms, normalized: normalized)
    }

    /// Removes template directives and URLs, and normalizes typographic apostrophes and dashes.
    static func clean(_ text: String) -> String {
        var value = text
            .replacingOccurrences(of: #"\{\{[^}]*\}\}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\{\{/?#?[^}]*\}\}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{2014}", with: " ")
            .replacingOccurrences(of: "\u{2013}", with: " ")
        value = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Words that carry no intent of their own, including tone words like "politely".
    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "of", "to", "in", "on", "at", "for", "from", "with", "by",
        "as", "is", "are", "was", "were", "be", "been", "being", "am", "it", "its", "it's", "this", "that",
        "these", "those", "i", "me", "my", "we", "our", "us", "you", "your", "he", "she", "they", "them",
        "their", "his", "her", "him", "so", "if", "then", "than", "just", "some", "any", "all", "can",
        "could", "would", "should", "will", "shall", "may", "might", "must", "do", "does", "did", "have",
        "has", "had", "here", "there", "about", "into", "out", "up", "down", "over", "very", "really",
        "want", "need", "like", "say", "saying", "write", "writing", "send", "sending", "something",
        "someone", "somebody", "how", "please", "pls", "politely", "polite", "kindly", "nicely",
        "gracefully", "quickly", "briefly", "professionally", "formally", "casually", "friendly", "short",
        "quick", "simple", "nice", "way", "thing", "things", "let", "get", "got", "make", "also", "not",
        "no", "yes", "too", "what", "which", "who", "whom", "when", "where", "why", "s", "t", "re", "ll",
        "ve", "d", "m", "n't", "ca", "wo",
        // Prepositions and time modifiers that qualify an intent rather than name one.
        "after", "before", "during", "while", "until", "since", "through", "across", "between", "again",
        "still", "today", "tomorrow", "yesterday", "tonight", "weekend", "monday", "tuesday", "wednesday",
        "thursday", "friday", "saturday", "sunday", "later", "soon", "asap",
        // Words every snippet is ("a reply", "a message"), and commands to Janus itself.
        "reply", "response", "respond", "answer", "message", "template", "text", "note", "add", "insert",
        "put", "type", "paste", "create", "use", "find", "show", "give", "people", "person", "one", "two",
        "three", "four", "five"
    ]
}

/// A small, deterministic concept lexicon for the meaning index. Each concept groups the words
/// and phrases people use for one intent ("decline", "meeting", "sign-off"), so a query like
/// "politely decline a meeting" finds a snippet titled "Scheduling Response" whose body says
/// "that time doesn't work for me". It needs no model and gives the same answer on every Mac.
public enum SemanticLexicon {
    public struct Concept: Equatable, Sendable {
        public var id: String
        /// A short description, used when a card has no better one, for example "email sign-off".
        public var gloss: String
        /// Single-word lemmas or surface forms.
        public var terms: Set<String>
        /// Multi-word phrases, matched on normalized text.
        public var phrases: [String]
    }

    public static let concepts: [Concept] = [
        Concept(id: "decline", gloss: "decline politely",
                terms: ["decline", "declining", "reject", "refuse", "unable", "unavailable", "busy", "regret", "regretfully", "unfortunately", "conflict", "pass"],
                phrases: ["can't make", "cannot make", "can not make", "won't be able", "will not be able", "not able to", "doesn't work", "does not work", "don't think i can", "have to pass", "not available", "can't attend", "cannot attend", "can't join", "unable to attend"]),
        Concept(id: "reschedule", gloss: "move a meeting",
                terms: ["reschedule", "rescheduling", "postpone", "postponing", "move", "push", "delay", "shift", "rebook", "rearrange"],
                phrases: ["another time", "different time", "new time", "push back", "move it", "later date", "another day", "other time"]),
        Concept(id: "meeting", gloss: "meeting",
                terms: ["meeting", "meet", "call", "invite", "invitation", "appointment", "schedule", "scheduling", "calendar", "standup", "agenda", "zoom", "session", "conference", "catchup", "sync", "slot"],
                phrases: ["catch up", "catch-up", "video call", "phone call"]),
        Concept(id: "thanks", gloss: "say thanks",
                terms: ["thank", "thanks", "thx", "appreciate", "appreciated", "grateful", "gratitude"],
                phrases: ["thank you", "many thanks"]),
        Concept(id: "followup", gloss: "follow up",
                terms: ["recap", "followup", "summary", "summarize", "debrief"],
                phrases: ["follow up", "follow-up", "following up", "next steps", "action items", "as discussed", "circling back", "checking in", "what we covered", "we discussed"]),
        Concept(id: "signoff", gloss: "email sign-off",
                terms: ["regards", "sincerely", "signature", "cheers", "closing", "goodbye", "farewell", "signoff"],
                phrases: ["best regards", "kind regards", "warm regards", "yours truly", "sign off", "sign-off", "best wishes", "all the best", "talk soon"]),
        Concept(id: "greeting", gloss: "greeting",
                terms: ["hello", "hi", "hey", "morning", "afternoon", "evening", "greet", "greeting", "greetings", "howdy", "wave"],
                phrases: ["good morning", "good afternoon", "good evening", "how are you"]),
        Concept(id: "date", gloss: "today's date",
                terms: ["date", "weekday"],
                phrases: ["what day", "current day", "current date", "today's date", "what's the date"]),
        Concept(id: "time", gloss: "the current time",
                terms: ["clock", "hour", "timestamp"],
                phrases: ["current time", "what time", "time now"]),
        Concept(id: "debug", gloss: "debug output",
                terms: ["log", "logging", "debug", "debugging", "print", "console", "trace", "printf", "println", "breakpoint"],
                phrases: ["console log", "print statement"]),
        Concept(id: "todo", gloss: "task checkbox",
                terms: ["todo", "task", "tasks", "checkbox", "checklist", "chore"],
                phrases: ["to-do", "to do", "check box", "action item"]),
        Concept(id: "ticket", gloss: "link to a support ticket",
                terms: ["ticket", "issue", "support", "bug", "jira", "incident", "helpdesk", "case"],
                phrases: ["support request", "bug report"]),
        Concept(id: "link", gloss: "insert a link",
                terms: ["link", "url", "website", "http", "https", "web", "site", "webpage", "homepage"],
                phrases: ["web page", "web address"]),
        Concept(id: "address", gloss: "mailing address",
                terms: ["address", "street", "city", "zip", "postal", "apartment", "suite"],
                phrases: ["mailing address", "home address", "shipping address", "street address", "zip code"]),
        Concept(id: "phone", gloss: "phone number",
                terms: ["phone", "mobile", "cell", "telephone", "tel", "number"],
                phrases: ["phone number", "cell number", "contact number"]),
        Concept(id: "email", gloss: "email address",
                terms: ["email", "e-mail", "inbox"],
                phrases: ["email address", "e-mail address"]),
        Concept(id: "apology", gloss: "apologize",
                terms: ["sorry", "apologize", "apologise", "apology", "apologies", "oops", "mistake"],
                phrases: ["my bad", "my apologies", "i apologize"]),
        Concept(id: "confirm", gloss: "confirm or accept",
                terms: ["confirm", "confirmation", "confirmed", "accept", "agree", "approve", "approved"],
                phrases: ["sounds good", "works for me", "see you then", "count me in", "happy to", "looking forward"]),
        Concept(id: "intro", gloss: "introduce someone",
                terms: ["introduce", "introduction", "intro", "connect", "connecting"],
                phrases: ["i'd like you to meet", "want to introduce", "let me introduce"]),
        Concept(id: "away", gloss: "out-of-office reply",
                terms: ["vacation", "holiday", "away", "ooo", "pto", "absence", "traveling", "travelling", "leave"],
                phrases: ["out of office", "out of the office", "limited access", "back on", "away from"]),
        Concept(id: "payment", gloss: "invoice or payment",
                terms: ["invoice", "payment", "pay", "bill", "billing", "receipt", "due", "amount", "price", "pricing", "quote", "cost", "charge", "fee", "unpaid", "owe", "outstanding"],
                phrases: ["past due", "amount due"]),
        Concept(id: "refund", gloss: "refund or return",
                terms: ["refund", "return", "exchange", "reimburse", "reimbursement", "chargeback"],
                phrases: ["money back"]),
        Concept(id: "shipping", gloss: "shipping update",
                terms: ["ship", "shipping", "shipment", "delivery", "deliver", "tracking", "package", "order", "parcel"],
                phrases: ["tracking number", "on its way", "has shipped"]),
        Concept(id: "feedback", gloss: "ask for feedback",
                terms: ["feedback", "review", "thoughts", "opinion", "survey", "input", "critique"],
                phrases: ["let me know what you think", "your thoughts"]),
        Concept(id: "reminder", gloss: "send a reminder",
                terms: ["remind", "reminder", "nudge", "deadline", "overdue", "pending", "chase"],
                phrases: ["gentle reminder", "friendly reminder", "just a reminder", "don't forget"]),
        Concept(id: "question", gloss: "ask a question",
                terms: ["question", "ask", "wondering", "clarify", "clarification", "curious"],
                phrases: ["quick question", "could you clarify"]),
        Concept(id: "congrats", gloss: "congratulate someone",
                terms: ["congratulations", "congrats", "celebrate", "kudos", "achievement", "milestone"],
                phrases: ["well done", "great job", "nice work"]),
        Concept(id: "welcome", gloss: "welcome someone",
                terms: ["welcome", "onboard", "onboarding", "joining", "aboard"],
                phrases: ["welcome aboard", "glad to have you"]),
        Concept(id: "code", gloss: "code snippet",
                terms: ["function", "func", "class", "import", "const", "var", "def", "code", "script", "bash", "shell", "command", "terminal", "snippet", "regex", "json", "html", "sql"],
                phrases: ["code block"]),
        Concept(id: "availability", gloss: "share your availability",
                terms: ["available", "availability", "free", "open", "slots", "times"],
                phrases: ["free time", "open slots", "does that work", "what works", "when works", "are you free"]),
        Concept(id: "cancel", gloss: "cancel something",
                terms: ["cancel", "cancellation", "cancelled", "canceled", "abort"],
                phrases: ["call off", "called off"]),
        Concept(id: "late", gloss: "running late",
                terms: ["late", "delayed", "behind", "tardy"],
                phrases: ["running late", "few minutes late", "be there soon", "on my way"]),
        Concept(id: "location", gloss: "share a location",
                terms: ["location", "directions", "map", "venue", "office", "parking", "room"],
                phrases: ["how to get", "meeting room"]),
        Concept(id: "emoji", gloss: "emoji or kaomoji",
                terms: ["emoji", "kaomoji", "smiley", "emoticon", "shrug", "face", "tableflip"],
                phrases: ["table flip"]),
        Concept(id: "sharing", gloss: "share a file or document",
                terms: ["attach", "attached", "attachment", "file", "document", "doc", "pdf", "deck", "slides", "share", "shared"],
                phrases: ["please find", "find attached"]),
        Concept(id: "request", gloss: "make a request",
                terms: ["request", "favor", "help", "assist", "assistance"],
                phrases: ["could you", "would you mind", "can you please"])
    ]

    /// Concepts that name what someone wants to do ("decline", "thank"), as opposed to what it is
    /// about ("meeting", "date"). Intents weigh more when a query matches a card.
    static let intentConcepts: Set<String> = [
        "decline", "reschedule", "thanks", "followup", "signoff", "greeting", "apology", "confirm",
        "intro", "away", "reminder", "question", "congrats", "welcome", "availability", "cancel", "late",
        "request", "feedback"
    ]

    /// Neighboring intents: a card with one earns half credit for a query with the other.
    static let relatedConcepts: [String: [String]] = [
        "decline": ["reschedule", "cancel"],
        "reschedule": ["decline", "availability", "late"],
        "cancel": ["decline", "reschedule"],
        "availability": ["reschedule", "confirm"],
        "confirm": ["availability"],
        "apology": ["late"],
        "late": ["apology", "reschedule"],
        "followup": ["reminder"],
        "reminder": ["followup"],
        "greeting": ["welcome"],
        "welcome": ["greeting"]
    ]

    /// Descriptions for common concept pairs, so fallback cards read like "decline or move a meeting".
    static let pairGlosses: [Set<String>: String] = [
        ["decline", "meeting"]: "decline or move a meeting",
        ["reschedule", "meeting"]: "decline or move a meeting",
        ["decline", "reschedule"]: "decline or move a meeting",
        ["followup", "meeting"]: "recap after a meeting",
        ["thanks", "meeting"]: "thank someone after a meeting",
        ["availability", "meeting"]: "share times to meet",
        ["cancel", "meeting"]: "cancel a meeting",
        ["late", "meeting"]: "say you're running late",
        ["confirm", "meeting"]: "confirm a meeting",
        ["ticket", "link"]: "link to a support ticket",
        ["thanks", "followup"]: "thank you and follow up",
        ["payment", "reminder"]: "remind about a payment",
        ["feedback", "request"]: "ask for feedback",
        ["greeting", "welcome"]: "welcome someone",
        ["apology", "late"]: "apologize for running late",
        ["apology", "decline"]: "decline with an apology",
        ["signoff", "email"]: "email sign-off",
        ["shipping", "reminder"]: "shipping reminder",
        ["refund", "payment"]: "refund a payment",
        ["debug", "code"]: "debug output"
    ]

    static let conceptsByID: [String: Concept] = Dictionary(uniqueKeysWithValues: concepts.map { ($0.id, $0) })

    /// Concepts mentioned in `analysis`, with how many times each was mentioned.
    public static func concepts(in analysis: TextLemmatizer.Analysis) -> [String: Double] {
        guard !analysis.words.isEmpty else { return [:] }
        var counts: [String: Double] = [:]
        let padded = " \(analysis.normalized) "
        for concept in concepts {
            var hits = 0.0
            // One hit per word, whether its surface form or its lemma is the listed term.
            for forms in analysis.wordForms where forms.contains(where: concept.terms.contains) {
                hits += 1
            }
            for phrase in concept.phrases where padded.contains(" \(phrase) ") {
                hits += 1
            }
            if hits > 0 {
                counts[concept.id] = hits
            }
        }
        return counts
    }

    /// Words in `analysis` that are explained by some concept, so the rest count as free keywords.
    static func conceptTerms(in analysis: TextLemmatizer.Analysis) -> Set<String> {
        var covered = Set<String>()
        let termSet = Set(analysis.terms)
        for concept in concepts {
            covered.formUnion(concept.terms.intersection(termSet))
            for phrase in concept.phrases where " \(analysis.normalized) ".contains(" \(phrase) ") {
                for word in phrase.split(separator: " ") {
                    covered.insert(String(word))
                }
            }
        }
        return covered
    }

    /// The best short description for a weighted set of concepts, or nil when there are none.
    static func gloss(for weights: [String: Double]) -> String? {
        let ranked = weights.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }
        guard let top = ranked.first else { return nil }
        // Prefer a pair description that includes the strongest concept.
        for other in ranked.dropFirst().prefix(3) {
            if let pair = pairGlosses[[top.key, other.key]] {
                return pair
            }
        }
        // Then any pair among the three strongest.
        let strongest = ranked.prefix(3).map(\.key)
        for first in strongest.indices {
            for second in strongest.indices where second > first {
                if let pair = pairGlosses[[strongest[first], strongest[second]]] {
                    return pair
                }
            }
        }
        return conceptsByID[top.key]?.gloss
    }
}
