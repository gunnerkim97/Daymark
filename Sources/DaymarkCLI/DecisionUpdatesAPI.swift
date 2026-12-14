extension Command {
    static var updateTools: [Command] {
        [Command("updates status", "Count outstanding updates and acknowledgments on explicitly shared decisions. No identities, text or dates.", .read)]
    }
}
