import Foundation

/// What a link is called on a card.
public struct HelpiiLinkName: Equatable, Sendable {
    public var site: String
    public var thing: String?

    public init(site: String, thing: String?) {
        self.site = site
        self.thing = thing
    }

    public init?(urlString: String) {
        guard let url = URL(string: urlString), var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let site = Self.siteName(host: host)
        self.init(site: site, thing: Self.thing(host: host, path: url.path.lowercased(), query: url.query?.lowercased() ?? "", site: site))
    }

    public var readyTitle: String { thing.map { "Your \($0) is ready" } ?? "Your \(site) link is ready" }
    public var chipTitle: String { thing ?? site }
    /// No thing "Open link"; a pull request "Open PR"; else "Open" and the thing's last word.
    public var buttonTitle: String {
        guard let thing else { return "Open link" }
        if thing.lowercased() == "pull request" { return "Open PR" }
        return "Open \(thing.split(separator: " ").last.map(String.init) ?? thing)"
    }

    private static let droppedSuffixes: Set<String> = ["com", "co", "org", "net", "io", "app", "ai", "dev", "in", "uk", "au", "ca", "de", "fr", "jp", "us", "so", "site", "me", "be", "ly", "tv", "gg"]

    private static let sites: [String: String] = [
        "github": "GitHub", "youtube": "YouTube", "youtu": "YouTube", "linkedin": "LinkedIn", "ebay": "eBay", "airbnb": "Airbnb", "booking": "Booking.com",
        "tripadvisor": "Tripadvisor", "doordash": "DoorDash", "ubereats": "Uber Eats", "instacart": "Instacart", "bestbuy": "Best Buy", "homedepot": "Home Depot",
        "walmart": "Walmart", "target": "Target", "etsy": "Etsy", "amazon": "Amazon", "flipkart": "Flipkart", "swiggy": "Swiggy", "zomato": "Zomato",
        "bigbasket": "BigBasket", "blinkit": "Blinkit", "zeptonow": "Zepto", "myntra": "Myntra", "nykaa": "Nykaa", "makemytrip": "MakeMyTrip", "x": "X", "twitter": "X",
        "reddit": "Reddit", "figma": "Figma", "notion": "Notion", "linear": "Linear", "stripe": "Stripe", "openai": "OpenAI", "chatgpt": "ChatGPT",
        "wikipedia": "Wikipedia", "imdb": "IMDb", "nytimes": "NYTimes", "producthunt": "Product Hunt", "ycombinator": "Y Combinator", "stackoverflow": "Stack Overflow",
        "apple": "Apple", "spotify": "Spotify", "netflix": "Netflix", "google": "Google", "kayak": "Kayak", "expedia": "Expedia", "skyscanner": "Skyscanner",
        "zillow": "Zillow", "craigslist": "Craigslist",
    ]

    private static func siteName(host: String) -> String {
        var labels = host.split(separator: ".").map(String.init)
        while labels.count > 1, let last = labels.last, droppedSuffixes.contains(last) { labels.removeLast() }
        let label = labels.last ?? host
        return sites[label] ?? (label.prefix(1).uppercased() + label.dropFirst())
    }

    /// First match wins.
    private static func thing(host: String, path: String, query: String, site: String) -> String? {
        func has(_ needles: String...) -> Bool { needles.contains { path.contains($0) } }
        switch host {
        case "docs.google.com":
            if has("/spreadsheets") { return "Google Sheet" }
            if has("/presentation") { return "Google Slides" }
            if has("/forms") { return "Google Form" }
            return "Google Doc"
        case "sheets.google.com": return "Google Sheet"
        case "slides.google.com": return "Google Slides"
        case "drive.google.com": return "Drive file"
        case "mail.google.com": return "email"
        case "calendar.google.com": return "calendar event"
        case "github.com":
            if has("/pull/") { return "pull request" }
            if has("/issues/") { return "GitHub issue" }
            if has("/releases") { return "GitHub release" }
            if has("/gist") { return "gist" }
            return path.split(separator: "/").count >= 2 ? "GitHub repo" : nil
        case "gist.github.com": return "gist"
        case "youtube.com", "youtu.be", "m.youtube.com": return has("/playlist") ? "YouTube playlist" : "YouTube video"
        case "figma.com": return "Figma file"
        default: break
        }
        if host.hasPrefix("maps.google.") || (host.hasPrefix("google.") && has("/maps")) { return "map" }
        if host == "linear.app", has("/issue/") { return "Linear issue" }
        if host.hasSuffix("notion.so") || host.hasSuffix("notion.site") { return "Notion page" }
        if host.hasSuffix("vercel.app") || host.hasSuffix("netlify.app") || host.hasSuffix("pages.dev") { return "website" }

        if has("/cart", "/basket", "/bag") { return "\(site) cart" }
        if has("/checkout") { return "\(site) checkout" }
        if has("/wishlist", "/registry") { return "\(site) wishlist" }
        if has("/order", "/your-orders") { return "\(site) order" }
        if has("/dp/", "/gp/product/", "/product", "/itm/", "/item", "/listing/", "/p/") { return "\(site) product" }
        if has("/search", "/s/") || query.contains("q=") || query.contains("k=") || host.hasPrefix("search.") { return "\(site) search" }
        if has("/rooms/", "/listing") { return "\(site) listing" }
        if has("/booking", "/reservation", "/hotel") { return "\(site) booking" }
        if has("/flights") { return "\(site) flights" }
        if has("/maps", "/place/", "/dir/") { return "map" }
        return nil
    }
}
