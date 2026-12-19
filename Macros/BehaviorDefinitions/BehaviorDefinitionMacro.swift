import Foundation
import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// App identity comes from the namespace. Both reader and function leaves use the same path grammar.
private struct AppMemberPath {
    let leaf: String

    init(_ arguments: LabeledExprListSyntax) throws {
        guard
            let literal = arguments.first(where: { $0.label?.text == "name" })?.expression.as(
                StringLiteralExprSyntax.self),
            literal.segments.count == 1, let name = literal.segments.first?.as(StringSegmentSyntax.self)?.content.text,
            name.wholeMatch(of: /[A-Za-z_][A-Za-z_0-9-]{0,63}/) != nil
        else { throw StateMacroError("Expected one local Action or State name, such as resize.") }
        leaf = name
    }

    var identifier: String { "Self.nodeDefinition.member(\(String(reflecting: leaf)))" }
}

/// Typed methods use the Swift external labels as wire keys. Input-based adapters retain their own decoder.
private struct InstanceArguments {
    let declaration: String
    let invocation: String
    let takesInput: Bool
    var keys: [String] = []
    var requiredKeys: [String] = []
    var validations: [String] = []
    var usesContext = false
    var usesState = false
    var contextRoute = false
    var injections: [String] = []
    var needsInvocation: Bool { usesContext || !injections.isEmpty }
    var requirements: String {
        guard !injections.isEmpty else { return "" }
        let slots = injections.map { "InjectionPaths" + $0 + ".slot" }.joined(separator: ", ")
        return ".requiring([\(slots)])"
    }

    static func injection(_ param: FunctionParameterSyntax) -> AttributeSyntax? {
        param.attributes.compactMap { $0.as(AttributeSyntax.self) }.first {
            $0.attributeName.trimmedDescription == "Inject"
        }
    }

    init(_ method: FunctionDeclSyntax) throws {
        let params = method.signature.parameterClause.parameters
        var choices: [String: String] = [:]
        if let action = method.attributes.compactMap({ $0.as(AttributeSyntax.self) }).first(where: {
            $0.attributeName.trimmedDescription == "Action"
        }), case .argumentList(let options) = action.arguments {
            if let route = options.first(where: { $0.label?.text == "route" }) {
                guard [".context", ".scheduled"].contains(route.expression.trimmedDescription) else {
                    throw StateMacroError("Use a literal Action route.")
                }
                contextRoute = route.expression.trimmedDescription == ".context"
            }
            if let values = options.first(where: { $0.label?.text == "values" }) {
                guard let dictionary = values.expression.as(DictionaryExprSyntax.self) else {
                    throw StateMacroError("Use a literal dictionary for Action values.")
                }
                if case .elements(let entries) = dictionary.content {
                    for entry in entries {
                        guard let literal = entry.key.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
                            let key = literal.segments.first?.as(StringSegmentSyntax.self)?.content.text,
                            choices.updateValue(entry.value.trimmedDescription, forKey: key) == nil
                        else { throw StateMacroError("Use unique literal argument names for Action values.") }
                    }
                }
            }
        }
        takesInput = !params.isEmpty
        if params.count == 1, let first = params.first, Self.injection(first) == nil,
            ["any FunctionInput", "FunctionInput"].contains(first.type.trimmedDescription)
        {
            guard choices.isEmpty else { throw StateMacroError("Use parameters for custom decoding.") }
            declaration = "[]"
            invocation = (first.firstName.text == "_" ? "" : first.firstName.text + ": ") + "input"
            return
        }
        if params.count == 1, let first = params.first, Self.injection(first) == nil,
            first.type.trimmedDescription.replacingOccurrences(of: " ", with: "") == "[String:String]"
        {
            guard choices.isEmpty else { throw StateMacroError("Use parameters for custom decoding.") }
            declaration = "[]"
            invocation = (first.firstName.text == "_" ? "" : first.firstName.text + ": ") + "input.call.parameters"
            return
        }
        var schema: [String] = []
        var args: [String] = []
        let kinds = ["String": "string", "Int": "integer", "Double": "number", "Bool": "boolean"]
        for param in params {
            let label = param.firstName.text
            let key = label == "_" ? param.secondName?.text ?? "" : label
            let type = param.type.trimmedDescription
            let prefix = label == "_" ? "" : label + ": "
            if let attribute = Self.injection(param) {
                guard case .argumentList(let options) = attribute.arguments, options.count == 1,
                    let argument = options.first, argument.label == nil,
                    let leaf = argument.expression.as(MemberAccessExprSyntax.self),
                    let provider = leaf.base?.as(MemberAccessExprSyntax.self), provider.base == nil,
                    param.defaultValue == nil, type.hasPrefix("any "), !type.hasSuffix("?")
                else { throw StateMacroError("Use @Inject(.provider.property) with a required protocol.") }
                let path = "." + provider.declName.baseName.text + "." + leaf.declName.baseName.text
                guard !injections.contains(path) else { throw StateMacroError("Duplicate injection: \(path)") }
                injections.append(path)
                args.append(prefix + "try injection.require(InjectionPaths" + path + ")")
                continue
            }
            if ["any FunctionInput", "FunctionInput"].contains(type) {
                guard !usesContext else { throw StateMacroError("Only one FunctionInput can be injected.") }
                usesContext = true
                args.append(prefix + "input")
                continue
            }
            if type == "ActionStateContext" {
                guard !usesContext, param.defaultValue == nil else {
                    throw StateMacroError("Use a single required ActionStateContext on an Action.")
                }
                usesState = true
                usesContext = true
                args.append(prefix + "try ActionStateContext.current(input)")
                continue
            }
            if type == "ActionExecutionContext" {
                guard !contextRoute else { throw StateMacroError("Use ActionStateContext for context commands.") }
                usesContext = true
                args.append(prefix + "input.context")
                continue
            }
            let optional = type.hasSuffix("?")
            let base = optional ? String(type.dropLast()) : type
            guard let kind = kinds[base], !key.isEmpty, param.defaultValue == nil else {
                throw StateMacroError("Use String, Int, Double, Bool or their optionals, or decode a FunctionInput.")
            }
            let literal = String(reflecting: key)
            keys.append(literal)
            if !optional { requiredKeys.append(literal) }
            var constraint = ""
            if let values = choices.removeValue(forKey: key) {
                guard base == "String" else { throw StateMacroError("Action values require a String argument.") }
                constraint = ", values: " + values
                validations.append(
                    "try arguments.validateChoices(\(literal), values: \(values))")
            }
            schema.append(".init(\(literal), type: .\(kind), required: \(!optional)\(constraint))")
            let decoder = optional ? "optionalArgument" : "argument"
            args.append(
                (label == "_" ? "" : label + ": ")
                    + "try arguments.\(decoder)(\(literal), as: \(base).self)")
        }
        guard choices.isEmpty else { throw StateMacroError("Unknown argument in Action values.") }
        declaration = "[" + schema.joined(separator: ", ") + "]"
        invocation = args.joined(separator: ", ")
    }
}

/// Generate explicit metadata factories; permissions and host bindings remain outside the macro.
public struct BehaviorDefinitionMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let function = declaration.as(FunctionDeclSyntax.self),
            case .argumentList(let arguments) = node.arguments
        else { throw MacroError.functionRequired }
        guard !function.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
            context.lexicalContext.contains(where: { $0.is(ClassDeclSyntax.self) })
        else { throw StateMacroError("@Action requires an instance method on a @Node class.") }
        let values = Dictionary(
            uniqueKeysWithValues: arguments.compactMap { argument in
                argument.label.map { ($0.text, argument.expression.trimmedDescription) }
            })
        let name = function.name.text
        let path = try AppMemberPath(arguments)
        let doc = values["doc"] ?? "Self.nodeDefinition.doc"
        let args = try InstanceArguments(function)
        let inferred = args.declaration
        let route = args.contextRoute ? ".routed(.context)" : ""
        if args.contextRoute
            && (!args.usesState || !args.injections.isEmpty
                || function.signature.effectSpecifiers?.asyncSpecifier != nil
                || ["start", "end", "pause", "resume"].contains(where: { values[$0] != nil }))
        {
            throw StateMacroError(
                "Context commands require a synchronous ActionStateContext handler without injected services or callbacks."
            )
        }
        let callbacks = ["start", "end", "pause", "resume"].filter { values[$0] != nil }
        for (first, second) in [("start", "end"), ("pause", "resume")] {
            guard (values[first] == nil) == (values[second] == nil) else {
                throw StateMacroError("Register both \(first) and \(second) handlers.")
            }
        }
        guard !callbacks.contains(where: { values[$0] == "nil" }) else {
            throw StateMacroError("Omit absent callbacks.")
        }
        let paired = values["start"] != nil
        let form = paired ? ".both" : ".single"
        let phaseParameter = callbacks.map { "\($0): @escaping ActionHandler, " }.joined()
        let phaseArgument = paired ? "phases: ActionTagPhases(start: start, end: end), " : ""
        let controls = values["pause"] == nil ? "" : ".supportingCallbacks(pause: pause, resume: resume)"
        let reflectedControls = values["pause"] == nil ? "" : ".supportingControls([\"pause\", \"resume\"])"
        let metadata = """
            path: \(path.identifier),
            declaration: \(name)Declaration,
            displayName: ActionLocalization.title(path: \(path.identifier), table: \(doc)),
            kind: \(values["kind"] ?? ".finite"), completion: ActionLocalization.completion(path: \(path.identifier), table: \(doc)),
            resources: \(values["resources"] ?? "[]"), timeout: \(values["timeout"] ?? "nil"),
            resolvingResources: \(values["resolvingResources"] ?? "nil"), dynamicTimeout: \(values["dynamicTimeout"] ?? "nil")\(phaseArgument.isEmpty ? "" : ", " + String(phaseArgument.dropLast(2)))
            """
        var adapters: [DeclSyntax] = []
        if !args.keys.isEmpty || !args.injections.isEmpty {
            guard values["parameters"] == nil else {
                throw StateMacroError("Typed Action parameters are declared by the Swift signature.")
            }
            let input =
                args.needsInvocation
                ? "_ input: any FunctionInput"
                : "_ arguments: ActionArguments"
            let setup = args.needsInvocation ? "let arguments = ActionArguments(input.call)" : ""
            let injection =
                args.injections.isEmpty
                ? ""
                : "let injection = InvocationInjection(input)"
                    + "; defer { injection.invalidate() }"
            let isAsync = function.signature.effectSpecifiers?.asyncSpecifier != nil
            let effects = (isAsync ? "async " : "") + "throws"
            let call =
                (function.signature.effectSpecifiers?.throwsClause == nil ? "" : "try ")
                + (isAsync ? "await " : "")
            let result = function.signature.returnClause?.trimmedDescription ?? ""
            adapters.append(
                DeclSyntax(
                    stringLiteral: """
                        func \(name)FromArguments(\(input)) \(effects) \(result) {
                            \(setup)
                            \(injection)
                            try arguments.validateAllowedKeys([\(args.keys.joined(separator: ", "))], required: [\(args.requiredKeys.joined(separator: ", "))])
                            \(args.validations.joined(separator: "\n"))
                            return \(call)self.\(name)(\(args.invocation))
                        }
                        """))
        }
        return adapters + [
            DeclSyntax(
                stringLiteral: """
                    public static var \(name)Declaration: ActionDeclaration {
                        ActionLocalization.declaration(path: \(path.identifier),
                            table: \(doc), hidden: \(values["hidden"] ?? "false"), parameters: \(values["parameters"] ?? inferred),
                            tagForm: \(form), resultType: \(function.signature.returnClause.map { String(reflecting: $0.type.trimmedDescription) } ?? "nil"))\(reflectedControls)\(route)
                    }
                    """),
            DeclSyntax(
                stringLiteral: """
                    public static func \(name)Definition(\(phaseParameter)handler: @escaping ActionHandler) -> ActionFunction {
                        return ActionFunction(\(metadata), handler: handler)\(controls)\(args.requirements)
                    }
                    """),
            DeclSyntax(
                stringLiteral: """
                    public static func \(name)Definition(\(phaseParameter)completing handler: @escaping ActionCompletionHandler) -> ActionFunction {
                        return ActionFunction(\(metadata), completing: handler)\(controls)\(args.requirements)
                    }
                    """),
        ]
    }
    enum MacroError: Error, CustomStringConvertible {
        case functionRequired
        var description: String {
            switch self {
            case .functionRequired: "@Action requires a function."
            }
        }
    }
}
@main struct BehaviorDefinitionPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        NodeMacro.self, NodeEventMacro.self, BehaviorDefinitionMacro.self, StateReaderMacro.self,
        StateObjectMacro.self,
    ]
}

private struct StateMacroError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private func managedType(_ type: String) -> String? {
    guard type.hasPrefix("StateField<"), type.hasSuffix(">") else { return nil }
    return String(type.dropFirst("StateField<".count).dropLast())
}

public struct StateReaderMacro: PeerMacro {
    public static func expansion(
        of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        if let property = declaration.as(VariableDeclSyntax.self), case .argumentList(let args) = node.arguments {
            guard !property.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
                property.bindings.count == 1, let binding = property.bindings.first,
                let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                let type = binding.typeAnnotation?.type.trimmedDescription,
                let owner = context.lexicalContext.compactMap({ $0.as(ClassDeclSyntax.self)?.name.text }).first
            else { throw StateMacroError("State properties require a name and an explicit Encodable type.") }
            let member = try AppMemberPath(args)
            let doc = "Self.nodeDefinition.doc"
            let scope = args.first { $0.label?.text == "scope" }?.expression.trimmedDescription ?? ".shared"
            let hidden = args.first { $0.label?.text == "hidden" }?.expression.trimmedDescription ?? "false"
            let payload = managedType(type)
            guard [".shared", ".owner"].contains(scope), scope == ".shared" || payload != nil,
                payload == nil || property.bindingSpecifier.text == "let"
            else { throw StateMacroError("Use an immutable StateField<Value> for managed State.") }
            let sample =
                payload == nil
                ? "try ActionStateProjection.snapshot(owner.\(name))"
                : "try owner.\(name).initialSnapshot(scope: \(scope))"
            let schema =
                args.first(where: { $0.label?.text == "type" })?.expression.trimmedDescription
                ?? "(\(payload ?? type)).stateSchema"
            return [
                DeclSyntax(
                    stringLiteral: """
                        static var \(name)State: ReadOnlyAppState<\(owner)> {
                            ActionLocalization.state(path: \(member.identifier), table: \(doc), schema: \(schema), hidden: \(hidden)) { owner in
                                \(sample)
                            }
                        }
                        """)
            ]
        }
        guard let function = declaration.as(FunctionDeclSyntax.self),
            case .argumentList(let arguments) = node.arguments
        else {
            throw StateMacroError("@State requires a property or a State reader method.")
        }
        guard !function.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
            !arguments.contains(where: { $0.label?.text == "scope" && $0.expression.trimmedDescription != ".shared" }),
            function.signature.parameterClause.parameters.isEmpty,
            let result = function.signature.returnClause?.type.trimmedDescription,
            let owner = context.lexicalContext.compactMap({ $0.as(ClassDeclSyntax.self)?.name.text }).first
        else {
            throw StateMacroError(
                "@State readers require a zero-argument instance method returning a typed value.")
        }
        let reader = "{ owner in try ActionStateProjection.snapshot(try await owner." + function.name.text + "()) }"
        let args = Dictionary(
            uniqueKeysWithValues: arguments.compactMap { arg in
                arg.label.map { ($0.text, arg.expression.trimmedDescription) }
            })
        let path = try AppMemberPath(arguments)
        let doc = "Self.nodeDefinition.doc"
        guard result != "MultimodalContextSnapshot" || args["type"] != nil else {
            throw StateMacroError("Multimodal State readers require an explicit type schema.")
        }
        let schema = args["type"] ?? "(\(result)).stateSchema"
        let name = function.name.text
        return [
            DeclSyntax(
                stringLiteral: """
                    static var \(name)State: ReadOnlyAppState<\(owner)> {
                        ActionLocalization.state(path: \(path.identifier),
                              table: \(doc), schema: \(schema), hidden: \(args["hidden"] ?? "false"), read: \(reader))
                    }
                    """)
        ]
    }
}

public struct StateObjectMacro: MemberMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard declaration.is(StructDeclSyntax.self) else { throw StateMacroError("Use @State on a projection struct.") }
        var limits: [String: String] = [:]
        if case .argumentList(let args) = node.arguments, let value = args.first(where: { $0.label?.text == "limits" })
        {
            guard let dictionary = value.expression.as(DictionaryExprSyntax.self) else {
                throw StateMacroError("Use a dictionary literal of field names and limits.")
            }
            if case .elements(let elements) = dictionary.content {
                for entry in elements {
                    guard let literal = entry.key.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
                        let key = literal.segments.first?.as(StringSegmentSyntax.self)?.content.text,
                        limits.updateValue(entry.value.trimmedDescription, forKey: key) == nil
                    else { throw StateMacroError("Limits require unique string literal field names.") }
                }
            }
        }
        var fields: [String] = []
        for member in declaration.memberBlock.members {
            guard let variable = member.decl.as(VariableDeclSyntax.self),
                !variable.modifiers.contains(where: { $0.name.text == "static" })
            else { continue }
            for binding in variable.bindings where binding.accessorBlock == nil {
                guard let key = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                    let type = binding.typeAnnotation?.type.trimmedDescription
                else { throw StateMacroError("State fields require explicit types.") }
                guard !variable.modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }) else {
                    throw StateMacroError("Keep private fields outside the public State projection.")
                }
                let base = "(\(type)).stateSchema"
                let schema = limits.removeValue(forKey: key).map { ".constrained(\(base), \($0))" } ?? base
                fields.append(
                    ".init(name: \(String(reflecting: key)), doc: \"\", type: \(schema))"
                )
            }
        }
        guard limits.isEmpty else {
            throw StateMacroError("Unknown State field in limits: " + limits.keys.sorted().joined(separator: ", "))
        }
        return [
            DeclSyntax(
                stringLiteral: "public static var stateSchema: ActionStateSchema { .object(["
                    + fields.joined(separator: ", ") + "]) }")
        ]
    }
}

/// Collect only explicitly annotated members of this class. Service helpers stay private to Swift.
private struct EventProperty {
    let name: String
    let leaf: String
    let payload: String
    let delivery: String

    init(_ property: VariableDeclSyntax, _ attribute: AttributeSyntax) throws {
        guard property.bindingSpecifier.text == "var", property.bindings.count == 1,
            property.modifiers.contains(where: { $0.name.text == "private" }),
            !property.modifiers.contains(where: { ["class", "static"].contains($0.name.text) }),
            let binding = property.bindings.first, binding.initializer == nil, binding.accessorBlock == nil,
            let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
            let type = binding.typeAnnotation?.type.as(IdentifierTypeSyntax.self), type.name.text == "Event",
            let arguments = type.genericArgumentClause?.arguments, arguments.count == 1,
            let value = arguments.first?.argument.trimmedDescription,
            case .argumentList(let args) = attribute.arguments,
            let literal = args.first?.expression.as(StringLiteralExprSyntax.self), literal.segments.count == 1,
            let local = literal.segments.first?.as(StringSegmentSyntax.self)?.content.text,
            local.wholeMatch(of: /[A-Za-z_][A-Za-z_0-9-]{0,63}/) != nil
        else { throw StateMacroError("Use @Event(\"name\") private var event: Event<Payload> on a Node.") }
        name = identifier
        leaf = local
        payload = value
        delivery =
            args.first(where: { $0.label?.text == "delivery" }).map {
                ", delivery: " + $0.expression.trimmedDescription
            } ?? ""
    }
}

public struct NodeEventMacro: PeerMacro, AccessorMacro {
    public static func expansion(
        of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let property = declaration.as(VariableDeclSyntax.self) else {
            throw StateMacroError("@Event requires an instance property.")
        }
        let event = try EventProperty(property, node)
        return ["private let _\(raw: event.name) = Event(Requests.Events.\(raw: event.name))"]
    }

    public static func expansion(
        of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AccessorDeclSyntax] {
        guard let property = declaration.as(VariableDeclSyntax.self) else { return [] }
        let event = try EventProperty(property, node)
        return ["get { _\(raw: event.name) }"]
    }
}

private struct RequestFactory {
    var labels: [String] = []
    var values: [String] = []
    var custom = false

    mutating func add(_ key: String, kind: String, optional: Bool) {
        let types = ["string": "String", "number": "Double", "integer": "Int", "boolean": "Bool"]
        guard let type = types[kind], key.wholeMatch(of: /[A-Za-z_][A-Za-z_0-9]*/) != nil else {
            custom = true
            return
        }
        let identifier = "\u{60}\(key)\u{60}"
        labels.append("\(identifier): \(type)" + (optional ? "? = nil" : ""))
        let encoded = optional ? "\(identifier).map(ActionArgumentValue.\(kind))" : ".\(kind)(\(identifier))"
        values.append("\"\(key)\": \(encoded)")
    }

    init(_ method: FunctionDeclSyntax, options: LabeledExprListSyntax) {
        if let inventory = options.first(where: { $0.label?.text == "parameters" }) {
            guard let array = inventory.expression.as(ArrayExprSyntax.self) else {
                custom = true
                return
            }
            for element in array.elements {
                guard let arguments = element.expression.as(FunctionCallExprSyntax.self)?.arguments,
                    let literal = arguments.first?.expression.as(StringLiteralExprSyntax.self),
                    let key = literal.segments.first?.as(StringSegmentSyntax.self)?.content.text
                else {
                    custom = true
                    return
                }
                let kind = arguments.first { $0.label?.text == "type" }?.expression.trimmedDescription ?? ".string"
                let required = arguments.first { $0.label?.text == "required" }?.expression.trimmedDescription ?? "true"
                guard ["true", "false"].contains(required) else {
                    custom = true
                    return
                }
                add(key, kind: String(kind.dropFirst()), optional: required == "false")
            }
        } else {
            for parameter in method.signature.parameterClause.parameters {
                let type = parameter.type.trimmedDescription
                if InstanceArguments.injection(parameter) != nil || type.hasSuffix("FunctionInput")
                    || type == "ActionExecutionContext" || type == "ActionStateContext"
                {
                    continue
                }
                let key = parameter.firstName.text == "_" ? parameter.secondName?.text ?? "" : parameter.firstName.text
                let kinds = ["String": "string", "Double": "number", "Int": "integer", "Bool": "boolean"]
                add(key, kind: kinds[type.replacingOccurrences(of: "?", with: "")] ?? "", optional: type.hasSuffix("?"))
            }
        }
    }

    func source(_ name: String, owner: String, output: String, access: String) -> String {
        let signature = custom ? "arguments: [String: ActionArgumentValue]" : labels.joined(separator: ", ")
        let dictionary = values.isEmpty ? "[:]" : "[" + values.joined(separator: ", ") + "]"
        let input = custom ? "arguments" : dictionary
        return """
            \(access)static func \u{60}\(name)\u{60}(\(signature)) -> NodeRequest<Self, \(output)> {
                NodeRequest(\(owner).nodeDefinition.member("\(name)"), \(input))
            }
            """
    }
}

public struct NodeMacro: MemberMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let owner = declaration.as(ClassDeclSyntax.self),
            owner.modifiers.contains(where: { $0.name.text == "final" }),
            case .argumentList(let args) = node.arguments,
            let literal = args.first(where: { $0.label?.text == "path" })?.expression.as(StringLiteralExprSyntax.self),
            literal.segments.count <= 1,
            let path = literal.segments.first?.as(StringSegmentSyntax.self)?.content.text
                ?? (literal.segments.isEmpty ? "" : nil),
            path.utf8.count <= 256,
            path.isEmpty
                || path.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                    $0.wholeMatch(of: /[A-Za-z_][A-Za-z_0-9-]{0,63}/) != nil
                }),
            let table = args.first(where: { $0.label?.text == "doc" })?.expression.trimmedDescription
        else { throw StateMacroError("@Node requires a final class, literal dotted path and documentation table.") }
        var children: [String] = []
        var declarations: [String] = []
        var functions: [String] = []
        var states: [String] = []
        var events: [EventProperty] = []
        var factories: [String] = []
        var members: [String] = []
        var keys: [String] = []
        func key(_ name: String, type: String, attributes: AttributeListSyntax, exported: Bool) throws {
            guard
                let attribute = attributes.compactMap({ $0.as(AttributeSyntax.self) }).first(where: {
                    $0.attributeName.trimmedDescription == "State"
                }),
                case .argumentList(let options) = attribute.arguments
            else { return }
            let leaf = try AppMemberPath(options).leaf
            let access =
                exported
                    || ["String", "Int", "Double", "Bool", "UInt64", "MultimodalContextSnapshot"].contains(
                        type.trimmingCharacters(in: CharacterSet(charactersIn: "?[]")))
                ? "public " : ""
            keys.append(
                "\(access)static let \u{60}\(leaf)\u{60} = StateKey<Requests, \(type)>(\(owner.name.text).\(name)State.declaration.path)"
            )
        }
        func has(_ attributes: AttributeListSyntax, _ macro: String) -> Bool {
            attributes.contains { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == macro }
        }
        for member in owner.memberBlock.members {
            if let child = member.decl.as(ClassDeclSyntax.self), has(child.attributes, "Node") {
                children.append("[\(child.name.text).nodeDefinition] + \(child.name.text).childDefinitions")
            }
            if let property = member.decl.as(VariableDeclSyntax.self),
                let attribute = property.attributes.compactMap({ $0.as(AttributeSyntax.self) })
                    .first(where: { $0.attributeName.trimmedDescription == "Event" })
            {
                let event = try EventProperty(property, attribute)
                guard !events.contains(where: { $0.leaf == event.leaf }),
                    path.utf8.count + (path.isEmpty ? 0 : 1) + event.leaf.utf8.count <= 256
                else { throw StateMacroError("Duplicate or oversized event path: \(event.leaf)") }
                events.append(event)
            }
            if let property = member.decl.as(VariableDeclSyntax.self), has(property.attributes, "State"),
                let name = property.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
            {
                if let type = property.bindings.first?.typeAnnotation?.type.trimmedDescription {
                    try key(
                        name, type: managedType(type) ?? type, attributes: property.attributes,
                        exported: property.modifiers.contains { $0.name.text == "public" })
                }
                if let type = property.bindings.first?.typeAnnotation?.type.trimmedDescription,
                    managedType(type) != nil,
                    let attribute = property.attributes.compactMap({ $0.as(AttributeSyntax.self) }).first(where: {
                        $0.attributeName.trimmedDescription == "State"
                    }),
                    case .argumentList(let options) = attribute.arguments
                {
                    let scope = options.first { $0.label?.text == "scope" }?.expression.trimmedDescription ?? ".shared"
                    states.append("self.\(name).bound(to: Self.\(name)State, scope: \(scope))")
                } else {
                    states.append("Self.\(name)State.bound(to: self).reading { self.\(name) }")
                }
            }
            if let method = member.decl.as(FunctionDeclSyntax.self), has(method.attributes, "State"),
                !method.modifiers.contains(where: { $0.name.text == "static" })
            {
                try key(
                    method.name.text, type: method.signature.returnClause?.type.trimmedDescription ?? "Void",
                    attributes: method.attributes, exported: method.modifiers.contains { $0.name.text == "public" })
                states.append(
                    "Self.\(method.name.text)State.bound(to: self).reading { try await self.\(method.name.text)() }")
            }
            if let method = member.decl.as(FunctionDeclSyntax.self), has(method.attributes, "Action"),
                !method.modifiers.contains(where: { $0.name.text == "static" })
            {
                let args = try InstanceArguments(method)
                let name = method.name.text

                let call: String
                if args.keys.isEmpty && args.injections.isEmpty {
                    call = "try await self.\(name)(\(args.invocation))"
                } else {
                    let source = args.needsInvocation ? "input" : "ActionArguments(input.call)"
                    call = "try await self.\(name)FromArguments(\(source))"
                }
                let returnsVoid = ["Void", "()"].contains(
                    method.signature.returnClause?.type.trimmedDescription ?? "Void")
                let body =
                    returnsVoid
                    ? call + "; return .completed"
                    : "let output = \(call); try NodeOutput.capture(output, for: input); return .value(try ActionLocalization.result(output))"
                let attribute = method.attributes.compactMap { $0.as(AttributeSyntax.self) }
                    .first { $0.attributeName.trimmedDescription == "Action" }!
                if case .argumentList(let options) = attribute.arguments,
                    let native = options.first(where: { $0.label?.text == "native" })
                {
                    guard native.expression.trimmedDescription == "true" else {
                        throw StateMacroError("Use native: true for a host-only Action or omit it.")
                    }
                } else {
                    declarations.append(owner.name.text + "." + name + "Declaration")
                }
                var bindings = ""
                if case .argumentList(let arguments) = attribute.arguments {
                    let output = method.signature.returnClause?.type.trimmedDescription ?? "Void"
                    let access =
                        method.modifiers.contains { $0.name.text == "public" }
                            || ["String", "Void", "Double", "Int", "Bool"].contains(output) ? "public " : ""
                    let leaf = try AppMemberPath(arguments).leaf
                    members.append(
                        "public static var \u{60}\(leaf)\u{60}: ActionDeclaration { \(owner.name.text).\(name)Declaration }"
                    )
                    factories.append(
                        RequestFactory(method, options: arguments).source(
                            leaf, owner: owner.name.text, output: output, access: access))
                    for argument in arguments {
                        guard let key = argument.label?.text,
                            ["start", "end", "pause", "resume"].contains(key)
                        else { continue }
                        let reference = argument.expression.trimmedDescription
                        guard let member = reference.split(separator: ".").last,
                            member.wholeMatch(of: /[A-Za-z_][A-Za-z_0-9]*/) != nil
                        else {
                            throw StateMacroError("Instance callbacks must reference a method on the Node class.")
                        }
                        bindings +=
                            "\(key): { input in try await self.\(member)(input) }, "
                    }
                }
                functions.append(
                    "Self.\(name)Definition(\(bindings)completing: { \(args.takesInput || !returnsVoid ? "input" : "_") in \(body) })"
                )
            }
        }
        let declaresChildren = owner.memberBlock.members.contains {
            $0.decl.as(VariableDeclSyntax.self)?.bindings.first?.pattern.trimmedDescription == "childDefinitions"
        }
        var generated = [
            DeclSyntax(
                stringLiteral:
                    "public static let nodeDefinition: ActionNodeDefinition = ActionNodeDefinition(path: \(literal), doc: \(table), declarations: { [\(declarations.joined(separator: ", "))] })"
            ),
            DeclSyntax(
                stringLiteral: "public var nodeFunctions: [ActionFunction] { [\(functions.joined(separator: ", "))] }"),
            DeclSyntax(stringLiteral: "public var nodeStates: [BoundAppState] { [\(states.joined(separator: ", "))] }"),
        ]
        let typedEvents = events.map {
            let member = "\(owner.name.text).nodeDefinition.member(\"\($0.leaf)\")"
            return "public static let \($0.name) = NodeEventKey<Requests, \($0.payload)>(\(member)\($0.delivery))"
        }
        generated.append(
            DeclSyntax(
                stringLiteral: """
                    public enum Requests: NodeNamespace {
                        public static let path = \(literal)
                        \(factories.joined(separator: "\n"))
                        public enum Members { \(members.joined(separator: "\n")) }
                        public enum States { \(keys.joined(separator: "\n")) }
                        public enum Events { \(typedEvents.joined(separator: "\n")) }
                    }
                    """))
        if !events.isEmpty {
            let bindings = events.map { "self.\($0.name).binding" }.joined(separator: ", ")
            generated.append(DeclSyntax(stringLiteral: "public var nodeEvents: [BoundNodeEvent] { [\(bindings)] }"))
        }
        if !declaresChildren {
            generated.append(
                DeclSyntax(
                    stringLiteral:
                        "public static var childDefinitions: [ActionNodeDefinition] { \(children.isEmpty ? "[]" : "[" + children.joined(separator: ", ") + "].flatMap { $0 }") }"
                ))
        }
        return generated
    }
}
