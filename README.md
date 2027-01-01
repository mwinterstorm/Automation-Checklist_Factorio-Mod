# Automation Checklist

Keep a personal checklist of the items and fluids you want to automate. Set a production target, see whether your factory is keeping up, and jump to the machines making it.

## Getting started

1. Open **Automation Checklist** from the shortcut bar or press **Ctrl+Shift+A**.
2. Use **Add item** or **Add fluid** to choose what to track.
3. Set a minimum rate for any row using **Set target**. Use the surface and time controls to choose where and over how long to measure production.
4. Group by status, hide either status, or click a column heading to sort. Click again to reverse the sort. Right-click a heading to restore checklist order.

## What counts as complete

- **Machine** checks for a configured producer, including an idle machine.
- **Rate > 0** checks for recent production reported by Factorio.
- **Both** requires a configured producer and recent production.

A target adds a minimum rate in every mode. For example, a target of 900 iron plates per minute over the one-minute window stays complete while that average meets the target. Checkmarks update as production changes.

The graph shows production across the selected window. **Inventory** shows items in your character's main inventory. **Logistics** totals items in stationary robot networks on the selected surfaces.

## Finding machines

Click the map icon on a row to enter remote view. Use the right arrow to visit the next charted machine and the pin icon to leave a personal location marker. Delete it with the trash can in the **Pins** list below the minimap. The pin marks the location, so it can stay after the machine is removed.

Machine counts and navigation cover assemblers, furnaces, mining drills and offshore pumps. Machine counts use configured recipe quality. Live production statistics also reflect items that receive random quality upgrades.

## Compatibility

Requires Factorio **2.1.10 or later in the 2.1 series**. Works with the base game and Space Age. When Quality is enabled, different qualities can be tracked as separate checklist entries.

Earlier checklist entries and targets carry over. The 0.4.0 update converts old checklist map tags to personal pins for forces with one player. Shared tags for forces with multiple players can be deleted from the map.
