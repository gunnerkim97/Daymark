extension Command {
    static var beforeTools: [Command] {
        [Command("before status", "Count pending checks and tasks for explicitly shared personal rules. No wording, names, dates or Memory links.", .read)]
    }
}
