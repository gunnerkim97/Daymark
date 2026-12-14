# Reading linked tasks

[Graphviz’s layered layout](https://graphviz.org/docs/layouts/dot/) places directed connections along a common reading direction. A short left-to-right neighborhood suits a desktop display. One task in the middle gives the eye a fixed point. A separate ordered list can expose distant layers and offers the same information to keyboard and screen reader users.

[Microsoft Project](https://support.microsoft.com/en-us/project/show-slack-in-your-project-in-project-desktop) describes critical tasks in terms of available slack. Daymark cannot infer a promised finish from prerequisites and estimates alone. It can give two concrete measures. Open effort counts each outstanding task once, even when two branches share the same prerequisite. The longest chain adds up the estimated minutes along a single route to the selected task. The difference can come from branches that are independent under the recorded links. One person may still need to do all that work.

[Asana’s dependency controls](https://help.asana.com/s/article/managing-tasks-and-dependencies-with-timeline) make different date-shifting choices available from the timeline. Daymark leaves scheduling decisions in Planner with an explicit preview. Browsing the graph never changes a time or deadline. A missing prerequisite should stay visible so a broken link cannot be mistaken for a free start.
