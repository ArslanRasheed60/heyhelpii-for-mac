import Foundation

/// A tool as sent to the model.
public struct TakeOverToolDefinition: Sendable, Equatable {
    public var name: String
    public var description: String
    public var inputSchema: TakeoverJSON

    public init(name: String, description: String, inputSchema: TakeoverJSON) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

/// The wording is not.
public enum TakeOverToolDefinitions {
    public static let offer = TakeOverToolDefinition(
        name: TakeOverController.offerToolName,
        description: "Offer to do on-screen steps for the user. A card asks for their yes; stop and do no steps until they agree.",
        inputSchema: [
            "type": "object",
            "properties": [
                "goal": ["type": "string", "description": "What you would do, in a few plain words."],
                "then": ["type": "string", "description": "What is left to do in the background once the screen step is done."],
                "say": ["type": "string", "description": "A short line to say with the offer, also shown on the card."],
            ],
        ])

    public static let start = TakeOverToolDefinition(
        name: TakeOverController.startToolName,
        description: "Start driving the screen after the user said yes. Always pass goal. Without a yes this raises the card instead.",
        inputSchema: [
            "type": "object",
            "properties": [
                "goal": ["type": "string", "description": "What you are about to do."]
            ],
            "required": ["goal"],
        ])

    public static let end = TakeOverToolDefinition(
        name: TakeOverController.endToolName,
        description: "Finish driving. Say what was done; for a job step include what was made and the full path of any saved file.",
        inputSchema: [
            "type": "object",
            "properties": [
                "summary": ["type": "string", "description": "One line on what was done."]
            ],
        ])

    public static let computer = TakeOverToolDefinition(
        name: TakeOverController.computerToolName,
        description: "Act on the user's screen while driving. Coordinates are pixels of the latest screenshot. Say one short sentence before each group of actions.",
        inputSchema: [
            "type": "object",
            "properties": [
                "actions": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "type": [
                                "type": "string",
                                "enum": .array(ComputerActionKind.allCases.map { .string($0.rawValue) }),
                            ],
                            "x": ["type": "number"],
                            "y": ["type": "number"],
                            "button": ["type": "string", "enum": ["left", "right", "middle"]],
                            "keys": ["type": "array", "items": ["type": "string"]],
                            "path": [
                                "type": "array",
                                "items": [
                                    "type": "object",
                                    "properties": ["x": ["type": "number"], "y": ["type": "number"]],
                                    "required": ["x", "y"],
                                ],
                            ],
                            "scroll_y": ["type": "number"],
                            "text": ["type": "string"],
                            "seconds": ["type": "number"],
                            "region": ["type": "array", "items": ["type": "number"], "minItems": 4, "maxItems": 4],
                        ],
                        "required": ["type"],
                    ],
                ]
            ],
            "required": ["actions"],
        ])

    public static let voiceTools = [offer, start, end]
    public static let all = [offer, start, end, computer]
}
