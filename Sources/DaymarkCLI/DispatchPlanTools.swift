extension Command {
    static var dispatchTools: [Command] {
        [Command("dispatch status", "Count trips, reservations and remaining visits for plans shared with tools. No places, dates or linked tasks.", .read)]
    }
}
