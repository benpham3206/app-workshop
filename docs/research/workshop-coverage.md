# App coverage

Run `make check` to see how many App Store categories and Games subcategories the starter covers. A kind is covered when every need in its inventory has implementation files and the generated example enables those capabilities.

[Apple's saved lists](../../config/coverage/lists.json) and the [coverage inventory](../../config/coverage/inventory.json) live beside the catalog. The inventory names the examples, the features each kind needs, and the gaps ranked by how many kinds need them across both workshops. For reach, the 18 Games subcategories replace the parent Games category. The comparison uses the needs of representative products. No kind in the inventory is covered yet: each needs at least one capability the starter does not have.

Each kind points to a product spec under [examples/kinds](../../examples/kinds). Several kinds can use the same starting spec. The check validates each kind's assignment and generates each distinct spec once. For example, Productivity uses the Reminders starter with notifications, widgets, and Siri. Its entry records custom records and sync as gaps.

To review a change in Apple's lists, run `make coverage-refresh`. It compares the live names with the saved lists and prints additions and removals. Review those changes before editing the inventory. The coverage workflow, run by hand, builds the covered examples with Xcode. It fails while no kind is covered, because then it builds nothing.

The inventory describes the factory's examples. Builders can generate a product in any category or outside this list.
