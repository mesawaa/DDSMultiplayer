DDS Scout
=========
Fly through the map without being stopped by anything, to look at places that cannot be
walked to. A mod of its own (UE4SS, Lua); not part of DDS Multiplayer and not in its zip.
Switch it off by deleting enabled.txt in this folder.

Keys (change them at the top of Scripts/main.lua)
  F2          take off / land where you are (you are set down on what is below you)
  F3          back to where you first took off, on foot, the map as it was
  F4          write a note to notes.txt: where you are, what you look at, the size of the room
  F5          triggers off / on (see below)
  Home        load every level of the map for this flight
  End         midday, rain and fog gone (the game's own clock: a save keeps it)
  PgUp/PgDn   faster / slower
While flying
  W A S D     along the view (look up and press W to climb)
  Space       straight up          Left Ctrl   straight down
  Left Shift  four times as fast   Left Alt    a fifth as fast
The game also acts on some of these keys: Left Shift is its sprint switch, Left Ctrl its
sneak switch. The keys for flying are in S.config at the top of Scripts/scout.lua.

The police
  While you fly, and while build mode is on (on foot too), the police leave you alone: no
  officer spots, searches or chases you, and a search or chase going on when it begins is
  called off. It uses the game's own "La Ballena's protection" flag, which also stops
  client orders while it holds; it goes back to what it was when you land or leave build
  mode, and a save made meanwhile is written with it as it was. The readout says
  "police blind" while it holds.

The readout (top left while flying)
  speed, your place (X Y Z, 100 units = 1 m), where you look (yaw, pitch), and what is in
  front of you: the thing's name, its kind, how far, its mesh, and the level it belongs to.
  It is on every screenshot you take, so a picture says where it was taken.

Console (F10 or ~)
  scout goto X Y Z      fly to a place
  scout level NAME      fly to the middle of a level; the name may be shortened (scout level club)
  scout levels          the names
  scout all             the same as Home
  scout speed N         units a second
  scout note WORDS      a note with a remark
  scout back            the same as F3
  scout day             the same as End
  scout night           23:00
  scout time H [M]      that hour of the same day

Interiors
  The game keeps its map in 79 levels (levels.txt lists them with the box each sits in).
  Most interiors are levels of their own that the game loads only when a player with
  collision walks into them. That is why you keep your collision while flying: fly into
  a shop and its furniture appears, as it would for a walking player.
  Home loads all 79 at once, so that nothing is missing wherever you look. F3 puts them
  back the way they were when you took off.
  F5 (triggers off) takes your collision away: nothing notices you (no area trigger, no
  door, no quest trigger), but interiors that load by trigger stay empty shells unless
  you have loaded every level with Home.

Saving
  Nothing here is written into a save. But a game saved while you are somewhere odd is
  saved with you there. Press F3 before the game saves (sleeping, the save screen), or
  scout in a save you do not care about.

Build mode (F1)
  Puts the game's own meshes (and lamps) into the world. The pieces are kept in a layout
  file (layouts/NAME.json in this folder) and put up again whenever a world is loaded.
  Nothing goes into the game's save.
  F1          build mode on / off
  R           the catalog: every mesh of the game as a picture, by group or by search; a
              click puts it into your hand, LAMP gives a lamp. R or right click closes it.
  Catalog marks
              The box in a card's top left corner marks it (green); the card itself still
              takes the mesh. Under the column of groups:
              MARK PAGE   marks every card of the page (again: unmarks them)
              CLEAR       unmarks everything
              HIDE        the marked meshes leave ALL, the game's groups and the search;
                          shown HIDDEN, the same button is UNHIDE
              ADD         the marked meshes into the group of your own named in the field
                          (made if it is new); your groups are listed above the game's
              TAKE OUT    shown one of your groups: the marked meshes out of it (an
                          emptied group goes)
              MARKED and HIDDEN in the column list what is marked and hidden. HIDE, ADD
              and TAKE OUT use up the marks. Everything is kept in catalog_user.json in
              this folder; catalog_lists.txt beside it lists the same (name, the game's
              group, mesh path) and is written again at every change.
  In hand     it rests on what you look at. Left click (or Enter) sets it down, right
              click throws it away (a piece you picked up goes back where it was).
  Pieces      left click selects the one you look at (green box), a second click picks it up
  Wheel , .   turn                     Arrows     move (Up = away from you)
  PgUp PgDn   up / down                = -        size (a lamp: brightness)
  [ ]         lamp reach               N, middle click   copy
  X, Delete   delete                   Z undo, Alt+Z redo
  Alt         fine steps (1 unit, 1 degree, 1%)
  5 grid   6 turn step   7 turn about yaw / pitch / roll   8 rest on surfaces / float
  9 solid or not (walk through)   0 lamp colour
  Groups      K marks the piece you look at (blue boxes); J makes the marked pieces one
              group and saves it as a model (models/NAME.json). A group is selected,
              picked up, moved, turned (flat only), sized, copied and deleted as one.
              Alt+K marks every piece inside the box round the marked ones (hidden
              parts). Alt+J takes a group apart. The catalog lists the models under MY MODELS.
  Console: scout build | catalog | layout NAME | layouts | show | hide | save | clear |
           put MESH | lamp | pos X Y Z | rot PITCH YAW ROLL | size S | undo | redo
           group [NAME] | ungroup | model NAME (the selected group saved as NAME) |
           models | take MODEL
  Layout files written by a script (not by build mode) may carry two more things a piece
  keeps when it is moved, copied or saved again:
    "mats": ["path", "", ...]   materials by slot, in place of the mesh's own ("" keeps it);
                                the map's own copies of many meshes use other materials
    "spot": true, "inner": 58, "outer": 80
                                a lamp that is a spot light shining along its pitch/yaw/roll
                                (the game's street lanterns: pitch -90, 130000, reach 2600)
    "mid": {"base": "material path", "tex": {"Param": "texture path"},
            "vec": {"Param": [r, g, b]}, "num": {"Param": n}}
                                a material made when the piece appears, from a base material
                                with other textures, colours and numbers, on every slot (the
                                desert sand on flat tiles where the map has no ground)
  and pieces that are one of the game's own Blueprint actors:
    {"kind": "actor", "cls": "/Game/.../X.X_C", "name": "a name", "props": {...}, x y z yaw}
                                props set on the actor once it is spawned; {"ref": "name"}
                                puts the actor piece of that name in (a sewer manhole and its
                                ladder, each told about the other). Nothing of it goes into
                                the game's save. In build mode it is held by a small blue ball.
  A layout may also hide the world's own actors while it is shown (put back when it is not):
    "hide": [{"name": "BlockingVolume2", "cls": "BlockingVolume", "level": "theCity"}, ...]
                                with "level" the actor is looked up by its path every 2 s (a
                                level that streams in later, such as the sewers, is caught);
                                without one every actor of the class is looked through, every 15 s
                                while any is missing. Hidden actors are also walked through.
  catalog.txt is made from the game's pak by catalog.py (run it again after a game update).
  Build mode tested in a game copy driven by script (simulated keys): the catalog, taking,
  resting on the floor, setting down, turning, moving, sizing, the settings keys, copy,
  selecting by looking, picking up and putting back, delete, undo, redo, lamps, saving,
  other layouts, hide / show, the layout coming back after a save is loaded. Not tested:
  real key presses and mouse clicks, wheel paging, typing in the search field.

What was tested, and what not
  Tested in a copy of the game driven by script: taking off, flying through a wall into
  the furniture shop (its rack and desks appear with collision, vanish with triggers
  off), notes, landing in the shop, landing from 4000 up, refusing to land under the
  map, every level (79 of 79 loaded, about 8 to 12 ms a frame), flying to levels by name,
  landing and taking off again, F3 (back at the exact starting place, levels as before).
  Not tested: the keys themselves. The test called the functions the keys call; nobody
  has pressed F2 yet.

Spline roads and navigation (2026-11-30)
- An actor piece of one of the game's splineRoad Blueprints may carry "spline": [start xyz, start tangent xyz, end xyz, end tangent xyz] in the actor's own space; its spline mesh is bent to it and its collision turned off (the layout brings its own).
- The game's people can walk on what a layout adds: build.lua "Navigation" (config Nav, NavSettle). The navmesh builds at runtime only while a layout's pieces go in or out and NavSettle seconds after.

2026-11-30 (second): actor pieces take "imp" (property = text, as the engine imports a default),
"refs" (array property = the actors of the named pieces), "join" ({cls, prop, where}: the actor is
added to an array of one of the world's own actors; removed when the piece leaves; checked every 5 s),
"call" (the actor's own functions, after the links). Config ShowHidden (false): collision-only pieces
are not shown or picked in build mode.

Actor pieces the game's save keeps (2026-11-30)
  keep = { property = value }   the actor keeps its save component; after a load the actor of its class with
                                those values that the save brought back is taken instead of a new one (of
                                several, the one in use stays). Hiding or reloading the layout leaves it in
                                the world; deleting the piece destroys it.
  poke = { { cls =, fn = } }    once the piece is linked, that function is called on every actor of the class.
  hold = { cls =, prop =, value =, timer =, least = }
                                until the piece is in the world and linked, actors of the class whose property
                                has that value keep their countdown at `least` seconds or more.
  Pieces with keep or hold come into the world before the others.

THE TOOL SCREEN (Backspace, in build mode or out of it; X, Backspace or the right mouse button closes it)
  WORLD    the clock (+1/+3/+6/+12 hours, on to 06:00/12:00/20:00/00:00), the police off or on (off lasts until the
           game is closed), the dealer level, the bank account, a stack of $5,000 into the pockets, the respect of
           every area (click an area, then 0 / -100 / +100 / MAX or a number and SET; UNLOCK AREA is the bare switch)
  LAYOUT   SAVE (also keeps a dated copy), SAVE AS, LOAD, CLEAR LAYOUT (click twice), EARLIER COPIES (click one twice
           to make it the layout again), whether a click picks a whole group or one piece, LOCK ALL / UNLOCK ALL
  OBJECTS  every piece, nearest first; by kind (doors, dead drops, client points, passer-by points, patrol points,
           people, lamps, other actors, locked) or by a search. GO flies to a piece and selects it alone. LOCK keeps
           it from being changed. The button before LOCK is the piece's own switch: DOOR: OPENS / SHUT / LOCKPICK
           for the game's doors and wickets (LOCKPICK: locked, opened with bobby pins, and locked again by the game
           now and then, as its own are), MODEL: UNSEEN / SEEN for a keyed gate door, SOLID / NOT SOLID for a model
           (one piece alone; the 9 key does it for what is looked at with its group). A model also has TAGS: YES / NO:
           whether its walls can be sprayed (see WHAT A SURFACE COUNTS AS)
  GROUPS   every group, nearest first: GO, LOCK
  PLACE    new pieces into the hand (the screen closes; set down like any other piece):
           POINTS                 a client point (day, or day and night), a passer-by point, a patrol point
           WHERE SOMEBODY STANDS  the spot of one of the co-op mod's people (a yellow post, the bar shows where he
                                  looks; the man moves there within a quarter of a minute)
           THE KEYED GATE         GATE DOOR, THIS SIDE / FAR SIDE: the game's gate door (using one puts the player in
                                  front of the other); PASS SELLER: the game's guard. One of each: the button picks up
                                  the one already there. What opens the doors and what the man sells is the co-op
                                  mod's: a pass of its own that opens these doors only (coop/gate.lua). A gate door's
                                  own model is seen while building and not in play (it goes in front of a door a
                                  building has already)
           GATES TO LOCKPICK      the game's chain-link wicket and its bar wicket, locked
           THINGS OF THE GAME     the game's searchable trash container in five colours (it fills at 12, 15, 17 and
                                  21 o'clock and is emptied at 7, as the game's are; what is in it is not written
                                  into a save), an ATM (it works once the game's bank is open), a hideout lamp with
                                  its switch (one group: the switch where it is set down, the lamp 1.5 m above it;
                                  Alt+click moves one of them alone)
           JUMPING OVER           the game's jump spot in the sizes the game uses: set on the line of a fence or wall
                                  (in the middle of its thickness, the arrow across it), 3.6 m of it (2.8 or 3 m for
                                  the two low ones) can then be jumped from both sides.
                                  Its two boxes are seen while building. Over 1.2 m the game lets nobody jump who
                                  carries 35 kg or more in the backpack
  A person put in by a layout stands where he is put (he is set on the ground when he is set down).

WHAT A SURFACE COUNTS AS
  The game goes by the physical material of what the view line meets: a wall is sprayed where it is "outer wall",
  the furniture of a rented hideout stands on "floor" and hangs on "wall". Most models have none of these. A piece
  is given one when it comes into the world (its `phys`: outerWall, wall, floor, ceiling, tableTop, or none):
    * inside the box of one of the layout's hideouts a flat piece is floor and an upright one wall, so a yard can be
      furnished like a room (nothing can be put higher than the hideout's box, which ends at the roofs);
    * anywhere else an upright model at least 2 m high and 2 m long is outer wall, unless it has a surface of the
      game's own already or its name says it is a plant, a wire or bar fence, a car, a lamp, a sign and the like.
  TAGS: YES / NO in the list sets it by hand for one piece. The view line goes by a model's simple collision shape:
  a model that has none cannot be sprayed, whatever is set.

HOW FAR A PIECE IS DRAWN
  Thousands of small things, each drawn from any distance and into every shadow, are what a big layout costs. Out of
  build mode a model is drawn only up to a distance that goes by its size (its longest side): under 1 m to 50 m,
  under 3 m to 90 m, under 6 m to 160 m, larger ones always; models under 1.5 m throw no shadow; a lamp shines for
  a viewer up to 90 m. In build mode everything is drawn from anywhere. The numbers are DrawFar, ShadowFrom and
  LampFar at the top of Scripts/build.lua. Measured in the Bends: a frame took 18 to 22 ms before, 10 to 13 with it.

THE WORLD'S OWN THINGS A LAYOUT HIDES (the layout file's "hide" list)
  They are looked for again every two seconds while the layout is shown: a level that streams out and in again brings
  its things back as new ones, and they are hidden again. An entry with a place ("at") is that thing only where it
  stands there: the game gives a door it makes anew when a save is loaded another name.

CHANGES THAT WAIT (layouts/NAME.edits.json)
  A file of changes beside a layout is worked off once, when the layout is next read: pieces taken away, changed,
  made into other pieces, or added, each named by what it is and where it stands. The layout as it was goes to
  layouts/history first, and so does the edits file with what became of each change (NAME_DATE_edits-made.txt).

IN BUILD MODE
  Alt + click     one piece of a group alone (a door without its house, one trash can): it is moved, turned,
                  copied or deleted without the rest. A dead drop's place on the map goes with its container.
  ;               lock / unlock the piece looked at (its group). A locked piece cannot be picked up, moved, turned,
                  sized or deleted.

DATED COPIES
  layouts/history/NAME_DATE_TIME_LABEL.json: the file as every session found it (start), every SAVE of the tool
  screen (saved), before a clear and before an earlier copy is loaded. The newest 40 of a layout are kept.

Console: scout tools | scout lock | scout unlock | scout saveas NAME | scout police on/off | scout skip HOURS [MINUTES]
  | scout dealer LEVEL | scout bank AMOUNT | scout cash [AMOUNT] | scout areas | scout respect AREA N
