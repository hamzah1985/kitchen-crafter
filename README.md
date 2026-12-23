# Kitchen Crafter for SketchUp

Design a kitchen one cabinet at a time, draw a run, or start from a kitchen set. Adjust fronts, finishes and dimensions, then inspect the individual panels and hardware in SketchUp.

![Oak kitchen with a working island and seating](docs/screenshots/02-oak-island-kitchen.png)

## Get started

1. [Download Kitchen Crafter from GitHub](https://github.com/hamzah1985/kitchen-crafter/archive/refs/heads/main.zip) and extract the ZIP.
2. Close SketchUp. Inside the extracted folder, copy **both** `kitchen_crafter.rb` and the entire `kitchen_crafter/` folder into your SketchUp **Plugins** directory. Keep them side by side.
3. Restart SketchUp and choose **Extensions â†’ Kitchen Crafter â†’ Open Kitchen Crafter**.

The GitHub ZIP contains the source. Use the manual installation steps above.

OpenCutList is optional. Kitchen Crafter classifies panels, edge bands and hardware. Configure stock thicknesses, sheet sizes, grain and edge widths in OpenCutList before preparing a cutting plan.

## Gallery

These screenshots show version 1.0.1. This source snapshot is version 1.0.3, build 330.

| Cabinet catalog | Kitchen sets |
| --- | --- |
| ![Catalog and placement preview](docs/screenshots/05-cabinet-catalog.png) | ![Kitchen set editor](docs/screenshots/06-kitchen-sets.png) |
| Sage Shaker corner | Navy galley |
| ![L-shaped kitchen](docs/screenshots/01-sage-shaker-corner.png) | ![Parallel kitchen runs](docs/screenshots/03-navy-galley.png) |

![Drawer storage on the working side of the island](docs/screenshots/04-island-working-side.png)

## Contributing

**Pull requests are welcome.** Fork this repository, create a branch and describe what your change fixes. Include a regression test where possible and before-and-after screenshots for visual changes. For bug reports, include your SketchUp version, operating system and steps to reproduce in a new model.

For development, copy both kitchen_crafter.rb and the kitchen_crafter directory into a separate SketchUp test profileâ€™s Plugins folder. Avoid loading two copies. The repository ZIP is source code, not an installable RBZ.

Run the included Ruby tests from the repository root with Ruby and Minitest installed.

~~~sh
ruby -Itest -e '(Dir["test/**/*_test.rb"] + Dir["kitchen_crafter/test/**/*_test.rb"]).sort.each { |file| require_relative file }'
~~~

Keep production Ruby compatible with Ruby 2.2. Store dimensions in millimetres. Preserve shared component definitions and material classifications when changing manufacturing geometry.

## License

Copyright Â© 2026 Bogdan Demchenko. Released under the [GNU General Public License version 3 only](LICENSE). Contributions are accepted under the same license.
