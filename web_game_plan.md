The rdc live viewer and compiler page is backed by a REST API over a page store. Rules and world state are both stored. You can publish your rules and others can then use them.
There are three different roles: Owner, Maintainer, Visitor. Spray and play tools can be subsetted to each.
Owners are the only ones who can edit rules. Editing rules keeps world state if possible (if the rules destroy a particle type, it is reset to a default value; this value also represents the initialization value for all cells and must be specified).
All players (in all roles) automatically simulate the world when they arrive, with automatic commits. Each role can undo the commits of the roles beneath it. Checking out a world acquires a short-lived lock. A higher role can overrule a lower roles’ lock.
Owners are the only ones who can pause. (Only enforced on client.)

WebGPU can be used to train agents for all playable states, using small actor-critic networks seeing the visible neighborhood (as determined by play rules), aiming to maximize score. During play, these networks drive the actions of as many playable agents as the GPU will support.

Alternatively, WebGPU can be explored as a fast simulation alternative for advancing simulation state. (Can update disjoint neighborhoods in parallel.) This can be an owner config option: GPU used for fast simulations (art worlds), or NPC simulation (agent worlds).

Server cost is extremely light: authentication, CRUD, popular worlds, popular rule sets, minimal social mechanisms (friend table, invitation tokens/links, message boards on each world moderated by owner & maintainers, announcements). A few scheduled lambda functions (assuming AWS) to update the popularity tables.

Implement some classic social games in this framework: Farmville, Frontierville.

Document the web API so that agents can build to it.
