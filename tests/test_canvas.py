"""Unit tests for gma_mapper.ui.canvas pure-Python helpers."""

import unittest

from gma_mapper.ui.canvas.animation import AnimationRegistry
from gma_mapper.ui.canvas.aoe import (
    aoe_grid_hatch_lines,
    compute_aoe_grids,
    compute_creature_aoe_grids,
    cycle_aoe_shape,
    find_creatures_in_aoe_grids,
    grid_intersection_distance,
)
from gma_mapper.ui.canvas.context_menu import (
    allowed_to_polymorph,
    apply_custom_reach_change,
    apply_polymorph,
    apply_size_change,
    build_spawned_creatures,
    build_token_tooltip,
    compute_elevation_change,
    toggle_status_condition,
)
from gma_mapper.ui.canvas.drawing import (
    compute_nudge_z,
    cycle_arc_mode,
    cycle_arrow_style,
    cycle_dash_style,
    cycle_join_style,
    cycle_spline_level,
    cycle_text_anchor,
    describe_element,
    snap_coord,
    snap_point,
    translate_element_coords,
)
from gma_mapper.ui.canvas.items import (
    are_opposing_creatures,
    compute_combat_threat_arrows,
    creature_image_candidates,
    creature_status_conditions,
    creature_status_transparent,
    creature_threat_boxes,
    elevation_badge_font_size,
    elevation_badge_style,
    format_target_distance,
    resolve_condition_markers,
)
from gma_mapper.ui.dialogs.distance_dialog import compute_creature_pair_distance
from gma_mapper.ui.canvas.scene import (
    BattleMapScene,
    grid_coord_label,
    grid_distance_feet,
    grid_to_scene_xy,
    ping_marker_radius,
    scene_to_grid_xy,
    snap_creature_grid_xy,
    visible_objects_bounds,
)


class TestCanvasHelpers(unittest.TestCase):
    def test_condition_markers_and_transparency(self) -> None:
        creature = {
            "ID": "c1",
            "Name": "Wizard",
            "Color": "blue",
            "Hidden": False,
            "Health": {"Condition": "dying", "IsFlatFooted": True, "IsStable": False},
            "StatusList": ["invisible", "bleed"],
        }
        conds = creature_status_conditions(creature)
        self.assertEqual(conds, ["dying", "flat-footed", "invisible", "bleed"])
        self.assertTrue(creature_status_transparent(creature))

        markers = resolve_condition_markers(creature)
        self.assertEqual(len(markers), 4)
        # dying uses '*' which resolves to creature's Color ('blue' -> '#0000ff')
        self.assertEqual(markers[0], ("/", "#0000ff", ""))
        # invisible uses '..black' -> shape 'O', color '#000000', dash '.'
        self.assertEqual(markers[2], ("O", "#000000", "."))

    def test_animation_registry(self) -> None:
        reg = AnimationRegistry()
        rec = reg.init_animation("fire:1.00", frames=3, speed_ms=50, loops=2)
        rec.running = True
        reg.add_frame("fire:1.00", 0, "F0")
        reg.add_frame("fire:1.00", 1, "F1")
        reg.add_frame("fire:1.00", 2, "F2")
        self.assertEqual(reg.current_pixmap("fire:1.00"), "F0")
        self.assertTrue(reg.step_tile("fire:1.00"))
        self.assertEqual(reg.current_pixmap("fire:1.00"), "F1")
        self.assertTrue(reg.step_tile("fire:1.00"))
        self.assertEqual(reg.current_pixmap("fire:1.00"), "F2")
        # End of loop 1 -> wraps to frame 0
        self.assertTrue(reg.step_tile("fire:1.00"))
        self.assertEqual(reg.current_pixmap("fire:1.00"), "F0")

    def test_grid_coords_and_ruler_distance(self) -> None:
        sx, sy = grid_to_scene_xy(2.0, 3.0)
        self.assertEqual((sx, sy), (100.0, 150.0))
        self.assertEqual(scene_to_grid_xy(100.0, 150.0), (2.0, 3.0))
        self.assertEqual(grid_coord_label(0.2, 0.2), "A1")
        self.assertEqual(grid_coord_label(2.0, 4.0), "C5")

        # 3 squares right, 4 squares down:
        # diag = 3 squares (floor(3*1.5) = 4 squares = 20 ft) + 1 straight (5 ft) = 25 ft PF, 25.0 ft Euclidean
        pf_ft, euc_ft, _ = grid_distance_feet(0.0, 0.0, 150.0, 200.0)
        self.assertEqual(pf_ft, 25.0)
        self.assertAlmostEqual(euc_ft, 25.0)

    def test_context_menu_elevation_and_conditions(self) -> None:
        self.assertEqual(compute_elevation_change(10, "+15"), 25)
        self.assertEqual(compute_elevation_change(25, "-10"), 15)
        self.assertEqual(compute_elevation_change(25, "0"), 0)

        mob = {"ID": "m1", "Name": "Goblin", "StatusList": ["prone"], "Hidden": False}
        diff1 = toggle_status_condition(mob, "shaken")
        self.assertEqual(diff1, {"StatusList": ["prone", "shaken"]})
        diff2 = toggle_status_condition(mob, "prone")
        self.assertEqual(diff2, {"StatusList": ["shaken"]})
        diff3 = toggle_status_condition(mob, "__hide__")
        self.assertEqual(diff3, {"Hidden": True})
        diff4 = toggle_status_condition(mob, "__clear__")
        self.assertEqual(diff4, {"StatusList": []})

    def test_context_menu_reach_size_and_polymorph(self) -> None:
        mob = {"ID": "m2", "Name": "Druid", "Size": "M", "DispSize": "M", "SkinSize": ["M*#human", "L#bear"], "Skin": 0}
        self.assertTrue(allowed_to_polymorph(mob))
        poly_diff = apply_polymorph(mob, 1)
        self.assertEqual(poly_diff["Skin"], 1)
        self.assertEqual(poly_diff["DispSize"], "L#bear")

        r1 = apply_custom_reach_change(mob, "-setnat", 15)
        self.assertTrue(r1["CustomReach"]["Enabled"])
        self.assertEqual(r1["CustomReach"]["Natural"], 15)
        self.assertGreaterEqual(r1["CustomReach"]["Extended"], 15)

        r2 = apply_custom_reach_change(mob, "-incrnat", 1)
        self.assertEqual(r2["CustomReach"]["Natural"], 20)

        sz_diff = apply_size_change(mob, "H")
        self.assertEqual(sz_diff["DispSize"], "H")

    def test_spawn_creatures_and_tooltip(self) -> None:
        batch = build_spawned_creatures(2.0, 3.0, "Goblin #1-4", sizes_str="S", color="red", creature_type="monster")
        self.assertEqual(len(batch), 4)
        self.assertEqual([b["Name"] for b in batch], ["Goblin #1", "Goblin #2", "Goblin #3", "Goblin #4"])
        self.assertEqual([b["Gx"] for b in batch], [2.0, 3.0, 4.0, 5.0])
        self.assertEqual(batch[0]["Size"], "S")

        tip = build_token_tooltip({
            "Name": "Valeros",
            "DispSize": "M",
            "Elev": 15,
            "MoveMode": 3,
            "Note": "Hasted",
            "StatusList": ["shaken"],
            "Health": {"MaxHP": 45, "LethalDamage": 10, "NonLethalDamage": 0, "TmpHP": 5},
            "Targets": ["Goblin #1"],
        })
        self.assertIn("Valeros (Size: M)", tip)
        self.assertIn("Elevation: +15 ft", tip)
        self.assertIn("Movement: Fly", tip)
        self.assertIn("Tag: Hasted", tip)
        self.assertIn("HP: 35/45 (+5 tmp)", tip)
        self.assertIn("Currently targeting: Goblin #1", tip)

        cands_alive = creature_image_candidates({"Name": "Goblin #2", "Skin": 0, "Killed": False})
        self.assertEqual(cands_alive[:2], ["#Goblin", "^0^Goblin"])
        cands_skin1 = creature_image_candidates({"Name": "Druid", "Skin": 1, "Killed": False})
        self.assertEqual(cands_skin1[:2], ["=Druid", "^1^Druid"])
        cands_killed = creature_image_candidates({"Name": "Goblin #2", "Skin": 0, "Killed": True})
        self.assertEqual(cands_killed[:2], ["%Goblin", "%#Goblin"])

    def test_populate_qmenu_if_pyside6_present(self) -> None:
        try:
            from PySide6.QtCore import QPointF
            from PySide6.QtWidgets import QApplication, QMenu
            from gma_mapper.ui.canvas.context_menu import populate_canvas_context_menu
            from gma_mapper.ui.canvas.scene import BattleMapScene
            from gma_mapper.ui.canvas.view import BattleMapView
        except ImportError:
            return

        _app = QApplication.instance() or QApplication([])
        scene = BattleMapScene()
        view = BattleMapView(scene)
        self.assertEqual(scene.sceneRect().left(), 0.0)
        self.assertEqual(scene.sceneRect().top(), 0.0)
        self.assertEqual(view.top_left_grid_label(), "A1")
        scene.place_someone({
            "ID": "p1",
            "Name": "Valeros",
            "Gx": 2.0,
            "Gy": 3.0,
            "Size": "M",
            "DispSize": "M",
            "SkinSize": ["M*#human", "L#enlarged"],
            "Skin": 0,
            "Color": "green",
            "CreatureType": 2,
        })
        pt = QPointF(125.0, 175.0)
        mobs = scene.mobs_at_scene_pos(pt)
        self.assertEqual(mobs, ["p1"])

        menu = QMenu()
        mutated: list[tuple[str, dict]] = []
        populate_canvas_context_menu(
            menu=menu,
            scene=scene,
            view=view,
            scene_pt=pt,
            on_mutate_mob=lambda mid, attrs: mutated.append((mid, attrs)),
            on_remove_mob=lambda _mid: None,
            on_spawn_mob=lambda _d: None,
            pc_templates={"p1": {"ID": "p1", "Name": "Valeros"}},
        )
        action_texts = [a.text() for a in menu.actions() if not a.isSeparator()]
        self.assertTrue(any("Toggle Condition for Valeros" in t for t in action_texts))
        self.assertTrue(any("Set Elevation for Valeros" in t for t in action_texts))
        self.assertTrue(any("Polymorph Valeros" in t for t in action_texts))
        self.assertTrue(any("Add Monster..." in t for t in action_texts))
        self.assertTrue(any("Distance from C4" in t for t in action_texts))
        self.assertTrue(any("Distance from Valeros..." in t for t in action_texts))

        # 0 creatures at empty grid cell A1 -> disabled "Distance from..."
        empty_menu = QMenu()
        populate_canvas_context_menu(
            menu=empty_menu,
            scene=scene,
            view=view,
            scene_pt=QPointF(25.0, 25.0),
            on_mutate_mob=lambda _mid, _attrs: None,
            on_remove_mob=lambda _mid: None,
            on_spawn_mob=lambda _d: None,
        )
        dist_none = next(a for a in empty_menu.actions() if a.text() == "Distance from...")
        self.assertFalse(dist_none.isEnabled())

        # Overlapping creatures -> "Distance From..." submenu listing each creature
        scene.place_someone({
            "ID": "m2",
            "Name": "01_Goblin",
            "Gx": 2.0,
            "Gy": 3.0,
            "Size": "M",
            "DispSize": "M",
            "CreatureType": 2,
        })
        multi_menu = QMenu()
        emitted_mob_ids: list[str] = []
        populate_canvas_context_menu(
            menu=multi_menu,
            scene=scene,
            view=view,
            scene_pt=pt,
            on_mutate_mob=lambda _mid, _attrs: None,
            on_remove_mob=lambda _mid: None,
            on_spawn_mob=lambda _d: None,
            on_distance_from_mob=emitted_mob_ids.append,
        )
        dist_sub_act = next(a for a in multi_menu.actions() if a.text() == "Distance From...")
        dist_sub = dist_sub_act.menu()
        self.assertIsNotNone(dist_sub)
        sub_labels = [a.text() for a in dist_sub.actions()]
        self.assertEqual(sub_labels, ["Valeros", "Goblin"])
        dist_sub.actions()[1].trigger()
        self.assertEqual(emitted_mob_ids, ["m2"])

    def test_drawing_snap_style_cyclers_and_nudge(self) -> None:
        # snap_coord with grid_scale=50.0
        self.assertEqual(snap_coord(23.0, 0), 23.0)
        self.assertEqual(snap_coord(23.0, 1), 0.0)
        self.assertEqual(snap_coord(26.0, 1), 50.0)
        self.assertEqual(snap_coord(13.0, 2), 25.0)
        self.assertEqual(snap_point(26.0, 13.0, 2), (25.0, 25.0))

        self.assertEqual(cycle_arrow_style("none"), "first")
        self.assertEqual(cycle_arrow_style("both"), "none")
        self.assertEqual(cycle_dash_style(""), "-")
        self.assertEqual(cycle_join_style("bevel"), "miter")
        self.assertEqual(cycle_arc_mode("pieslice"), "chord")
        self.assertEqual(cycle_text_anchor("center"), "w")
        self.assertEqual(cycle_spline_level(0), 1)
        self.assertEqual(cycle_spline_level(9), 0)

        elem = {"ID": "e1", "X": 100.0, "Y": 200.0, "Points": [{"X": 150.0, "Y": 250.0}]}
        diff = translate_element_coords(elem, -10.0, 25.0)
        self.assertEqual(diff["X"], 90.0)
        self.assertEqual(diff["Y"], 225.0)
        self.assertEqual(diff["Points"], [{"X": 140.0, "Y": 275.0}])

        elems = {
            "e1": {"ID": "e1", "Z": 10},
            "e2": {"ID": "e2", "Z": 20},
        }
        self.assertEqual(compute_nudge_z(elems, "e1", "up"), 11)
        self.assertEqual(compute_nudge_z(elems, "e1", "front"), 21)
        self.assertIsNone(compute_nudge_z(elems, "e1", "front"))
        self.assertEqual(compute_nudge_z(elems, "e1", "back"), 19)

        desc = describe_element("LS-RECT", {"X": 50, "Y": 100, "Z": 10, "Line": "black", "Fill": "red", "Width": 2, "Layer": "walls"})
        self.assertEqual(desc, "rect (black/red) @(50,100,10); w=2; [walls]")

    def test_creature_grid_snap_and_visible_bounds(self) -> None:
        # Medium creature with "nil" (by creature size) snaps to full squares
        self.assertEqual(
            snap_creature_grid_xy(135.0, 185.0, {"Size": "M"}, "nil"),
            (2.0, 3.0),
        )
        # Tiny creature (size 0.5 < 1.0) with "nil" snaps to half squares
        self.assertEqual(
            snap_creature_grid_xy(135.0, 185.0, {"Size": "T"}, "nil"),
            (2.5, 3.5),
        )
        # Explicit quarter-square snap ("0.25")
        self.assertEqual(
            snap_creature_grid_xy(115.0, 165.0, {"Size": "M"}, "0.25"),
            (2.25, 3.25),
        )

        # visible_objects_bounds
        self.assertIsNone(visible_objects_bounds([], []))
        bounds = visible_objects_bounds(
            [{"X": 100.0, "Y": 200.0, "Points": [{"X": 300.0, "Y": 400.0}]}],
            [{"Gx": 2.0, "Gy": 4.0, "Size": "M", "Hidden": False}],
        )
        self.assertEqual(bounds, (100.0, 200.0, 300.0, 400.0))

    def test_spell_aoe_shapes_spread_and_targets(self) -> None:
        self.assertEqual(cycle_aoe_shape("radius"), "cone")
        self.assertEqual(cycle_aoe_shape("cone"), "ray")
        self.assertEqual(cycle_aoe_shape("ray"), "radius")
        self.assertEqual(grid_intersection_distance(0, 0, 3, 4), 5)

        # 5-ft (1-square) radius around intersection (4, 4) -> 4 squares: (3,3), (4,3), (3,4), (4,4)
        r1 = compute_aoe_grids(4, 4, 5, 4, shape="radius")
        self.assertEqual(set(r1), {(3, 3), (4, 3), (3, 4), (4, 4)})

        # 20-ft (4-square) fireball radius around intersection (10, 10) -> 44 squares in d20 template
        r4 = compute_aoe_grids(10, 10, 14, 10, shape="radius")
        self.assertEqual(len(r4), 44)

        # Ray from (2, 2) to (6, 2)
        ray_grids = compute_aoe_grids(2, 2, 6, 2, shape="ray")
        self.assertTrue(len(ray_grids) >= 4)

        # Cone from (5, 5) to (8, 5) (3-square / 15-ft cone east)
        cone_grids = compute_aoe_grids(5, 5, 8, 5, shape="cone")
        self.assertTrue(len(cone_grids) > 0)
        self.assertTrue(all(gx >= 5 for gx, _ in cone_grids))

        # Spread blocked by vertical wall along x = 250.0 (gx = 5)
        unblocked_spread = compute_aoe_grids(4, 4, 6, 4, shape="radius", spread=True)
        wall = [(250.0, 0.0, 250.0, 500.0)]
        blocked_spread = compute_aoe_grids(
            4, 4, 6, 4, shape="radius", spread=True, barrier_segments=wall, grid_scale=50.0
        )
        self.assertTrue(any(gx >= 5 for gx, _ in unblocked_spread))
        self.assertTrue(all(gx < 5 for gx, _ in blocked_spread))

        # Creature perimeter emanation (1-square radius around Medium creature at (4, 4) -> 9 squares (3x3))
        mob = {"ID": "m1", "Name": "Cleric", "Gx": 4.0, "Gy": 4.0, "Size": "M", "DispSize": "M"}
        emanation = compute_creature_aoe_grids(mob, 1)
        self.assertEqual(len(emanation), 9)
        self.assertIn((4, 4), emanation)
        self.assertIn((3, 3), emanation)
        self.assertIn((5, 5), emanation)

        # Target detection inside AoE grids
        creatures = {
            "m1": mob,
            "m2": {"ID": "m2", "Name": "Goblin #1", "Gx": 3.0, "Gy": 3.0, "Size": "S", "Hidden": False},
            "m3": {"ID": "m3", "Name": "Orc #1", "Gx": 9.0, "Gy": 9.0, "Size": "M", "Hidden": False},
        }
        hits = find_creatures_in_aoe_grids(r1, creatures)
        self.assertEqual(hits, ["Cleric", "Goblin #1"])

        # Hatch lines per square: 7 diagonal segments
        self.assertEqual(len(aoe_grid_hatch_lines(2, 3, local_aura=False)), 7)
        self.assertEqual(len(aoe_grid_hatch_lines(2, 3, local_aura=True)), 7)

    def test_ping_marker_and_shift_left_click(self) -> None:
        # 15 steps (0..14): 3 cycles of [40, 30, 20, 10, 0]
        expected_radii = [40.0, 30.0, 20.0, 10.0, 0.0] * 3
        self.assertEqual([ping_marker_radius(s) for s in range(15)], expected_radii)
        self.assertIsNone(ping_marker_radius(-1))
        self.assertIsNone(ping_marker_radius(15))

        try:
            from PySide6.QtCore import QEvent, QPointF, Qt
            from PySide6.QtGui import QMouseEvent
            from PySide6.QtWidgets import QApplication
            from gma_mapper.ui.canvas.view import BattleMapView

            app = QApplication.instance() or QApplication([])
            _ = app
            scene = BattleMapScene()
            view = BattleMapView(scene)
            emitted_marks: list[tuple[float, float]] = []
            view.mark_requested.connect(lambda sx, sy: emitted_marks.append((sx, sy)))

            # Simulate Shift+LeftMouse press at viewport point (120, 160)
            ev = QMouseEvent(
                QEvent.Type.MouseButtonPress,
                QPointF(120.0, 160.0),
                QPointF(120.0, 160.0),
                Qt.MouseButton.LeftButton,
                Qt.MouseButton.LeftButton,
                Qt.KeyboardModifier.ShiftModifier,
            )
            view.mousePressEvent(ev)
            self.assertEqual(len(emitted_marks), 1)
            self.assertEqual(len(scene.marks), 1)
            self.assertEqual(emitted_marks[0], scene.marks[0])
            self.assertEqual(len(scene._active_pings[scene.marks[0]]), 2)

            # Place a creature at (2, 2) -> scene [100, 150) x [100, 150) with reach/AoE margin
            scene.add_or_update_token(
                "p1",
                {
                    "ID": "p1",
                    "Name": "Valeros",
                    "Gx": 2.0,
                    "Gy": 2.0,
                    "Size": "M",
                    "CreatureType": 2,
                    "AoE": {"Radius": 4.0, "Color": "cyan"},
                },
            )
            dragged: list[tuple[str, float, float]] = []
            selected: list[str] = []
            view.token_dragged.connect(lambda cid, gx, gy: dragged.append((cid, gx, gy)))
            view.token_selected.connect(lambda cid: selected.append(cid))

            # Left-clicking empty background at (220, 220) (inside AoE boundingRect, outside token footprint) does nothing
            press_bg = QMouseEvent(
                QEvent.Type.MouseButtonPress,
                QPointF(220.0, 220.0),
                QPointF(220.0, 220.0),
                Qt.MouseButton.LeftButton,
                Qt.MouseButton.LeftButton,
                Qt.KeyboardModifier.NoModifier,
            )
            rel_bg = QMouseEvent(
                QEvent.Type.MouseButtonRelease,
                QPointF(220.0, 220.0),
                QPointF(220.0, 220.0),
                Qt.MouseButton.LeftButton,
                Qt.MouseButton.NoButton,
                Qt.KeyboardModifier.NoModifier,
            )
            view.mousePressEvent(press_bg)
            view.mouseReleaseEvent(rel_bg)
            self.assertEqual(selected, [])
            self.assertEqual(dragged, [])
            self.assertEqual((scene.creatures["p1"].gx, scene.creatures["p1"].gy), (2.0, 2.0))

            # Left-clicking directly on the token at (125, 125) without dragging selects it without moving it
            press_tok = QMouseEvent(
                QEvent.Type.MouseButtonPress,
                QPointF(125.0, 125.0),
                QPointF(125.0, 125.0),
                Qt.MouseButton.LeftButton,
                Qt.MouseButton.LeftButton,
                Qt.KeyboardModifier.NoModifier,
            )
            rel_tok = QMouseEvent(
                QEvent.Type.MouseButtonRelease,
                QPointF(125.0, 125.0),
                QPointF(125.0, 125.0),
                Qt.MouseButton.LeftButton,
                Qt.MouseButton.NoButton,
                Qt.KeyboardModifier.NoModifier,
            )
            view.mousePressEvent(press_tok)
            view.mouseReleaseEvent(rel_tok)
            self.assertEqual(selected, ["p1"])
            self.assertEqual(dragged, [])
            self.assertEqual((scene.creatures["p1"].gx, scene.creatures["p1"].gy), (2.0, 2.0))
        except ImportError:
            scene = BattleMapScene()
            scene.flash_mark(120.0, 160.0)
            self.assertEqual(scene.marks, [(120.0, 160.0)])

    def test_combat_mode_threat_boxes_for_pcs_and_npcs(self) -> None:
        # Medium PC (1x1 icon at [0, 50) x [0, 50)) threatens 1 square (50 px) on each side -> (-50, -50, 150, 150)
        pc_boxes = creature_threat_boxes(
            {"ID": "p1", "Name": "Valeros", "Size": "M", "CreatureType": 2, "Reach": 0}
        )
        self.assertEqual(pc_boxes, {"natural": (-50.0, -50.0, 150.0, 150.0)})

        # NPC without explicit Size defaults to Medium ("M") natural threat box
        npc_default = creature_threat_boxes({"ID": "m1", "Name": "Goblin #1", "CreatureType": 1})
        self.assertEqual(npc_default, {"natural": (-50.0, -50.0, 150.0, 150.0)})

        # Medium creature with Extended Reach active (Reach=1) has both natural and extended boxes
        reach_boxes = creature_threat_boxes(
            {"ID": "p2", "Name": "Seoni", "Size": "M", "CreatureType": 2, "Reach": 1}
        )
        self.assertEqual(
            reach_boxes,
            {
                "natural": (-50.0, -50.0, 150.0, 150.0),
                "extended": (-100.0, -100.0, 250.0, 250.0),
            },
        )

        # Large (tall) NPC (2x2 icon at [0, 100) x [0, 100), 2-square natural reach) -> (-100, -100, 300, 300)
        large_npc = creature_threat_boxes(
            {"ID": "m2", "Name": "Ogre", "Size": "L", "CreatureType": 1, "Reach": 0}
        )
        self.assertEqual(large_npc, {"natural": (-100.0, -100.0, 300.0, 300.0)})

        # Killed creatures do not threaten any area
        killed_boxes = creature_threat_boxes(
            {"ID": "m3", "Name": "Dead Orc", "Size": "M", "CreatureType": 1, "Killed": True}
        )
        self.assertEqual(killed_boxes, {})

        try:
            from PySide6.QtGui import QImage, QPainter
            from PySide6.QtWidgets import QApplication, QStyleOptionGraphicsItem

            _app = QApplication.instance() or QApplication([])
            scene = BattleMapScene()
            pc_tok = scene.place_someone(
                {
                    "ID": "p1",
                    "Name": "Valeros",
                    "Gx": 3.0,
                    "Gy": 3.0,
                    "Size": "M",
                    "Color": "green",
                    "CreatureType": 2,
                }
            )
            npc_tok = scene.place_someone(
                {
                    "ID": "m1",
                    "Name": "Goblin #1",
                    "Gx": 6.0,
                    "Gy": 3.0,
                    "Size": "M",
                    "Color": "red",
                    "CreatureType": 1,
                }
            )

            def _render_token(tok: object) -> QImage:
                img = QImage(200, 200, QImage.Format.Format_ARGB32_Premultiplied)
                img.fill(0)
                p = QPainter(img)
                p.translate(75.0, 75.0)
                opt = QStyleOptionGraphicsItem()
                tok.paint(p, opt, None)  # type: ignore[attr-defined]
                p.end()
                return img

            img_no_combat = _render_token(pc_tok)
            # At local (-50, 25) -> image (25, 100), left midpoint of the threat circle is transparent when not in combat
            self.assertEqual(img_no_combat.pixelColor(25, 100).alpha(), 0)

            scene.set_combat_state(True)
            self.assertTrue(pc_tok.combat_mode)
            self.assertTrue(npc_tok.combat_mode)

            img_pc_combat = _render_token(pc_tok)
            img_npc_combat = _render_token(npc_tok)
            # In combat mode, the threat circle is drawn along the ellipse inscribed in (-50, -50, 150, 150):
            # check left tangent arc around local (-50, 25) -> image (25, 95..105), and verify corner (-50, -50) -> (25, 25) is empty
            pc_arc_drawn = any(img_pc_combat.pixelColor(25, y).alpha() > 0 for y in range(95, 106))
            npc_arc_drawn = any(img_npc_combat.pixelColor(25, y).alpha() > 0 for y in range(95, 106))
            self.assertTrue(pc_arc_drawn)
            self.assertTrue(npc_arc_drawn)
            self.assertEqual(img_pc_combat.pixelColor(25, 25).alpha(), 0)
            self.assertEqual(img_npc_combat.pixelColor(25, 25).alpha(), 0)
        except ImportError:
            pass

    def test_combat_melee_threat_arrows_between_opposing_creatures(self) -> None:
        pc1 = {"ID": "p1", "Name": "Valeros", "Gx": 2.0, "Gy": 2.0, "Size": "M", "Color": "green", "CreatureType": 2}
        pc2 = {"ID": "p2", "Name": "Kyra", "Gx": 2.0, "Gy": 3.0, "Size": "M", "Color": "green", "CreatureType": 2}
        gob1 = {"ID": "m1", "Name": "Goblin #1", "Gx": 3.0, "Gy": 2.0, "Size": "M", "Color": "red", "CreatureType": 1}
        gob_far = {"ID": "m2", "Name": "Goblin #2", "Gx": 7.0, "Gy": 2.0, "Size": "M", "Color": "red", "CreatureType": 1}

        self.assertFalse(are_opposing_creatures(pc1, pc2))
        self.assertTrue(are_opposing_creatures(pc1, gob1))
        # Also opposing if same CreatureType (or 0) but different colors
        self.assertTrue(
            are_opposing_creatures(
                {"ID": "a", "Color": "blue", "CreatureType": 0},
                {"ID": "b", "Color": "red", "CreatureType": 0},
            )
        )

        # pc1 (2,2), pc2 (2,3), and gob1 (3,2) are all within 1-square melee range of gob1,
        # while pc1 and pc2 are allies (same color/type) so they do not threaten each other,
        # and gob_far (7,2) is out of range.
        arrows = compute_combat_threat_arrows({"p1": pc1, "p2": pc2, "m1": gob1, "m2": gob_far})
        pairs = {(src, dst) for src, dst, *_ in arrows}
        self.assertEqual(pairs, {("p1", "m1"), ("m1", "p1"), ("p2", "m1"), ("m1", "p2")})
        for _src, _dst, x0, y0, x1, y1 in arrows:
            self.assertGreater(abs(x1 - x0) + abs(y1 - y0), 10.0)

        # When gob1 moves out of melee range to (5, 2), no threat arrows remain
        gob1_moved = dict(gob1, Gx=5.0, Gy=2.0)
        self.assertEqual(
            compute_combat_threat_arrows({"p1": pc1, "p2": pc2, "m1": gob1_moved}),
            [],
        )

        # If pc1 activates a reach weapon (Reach=1, 2-square reach) and gob1 is 2 squares away at (4, 2),
        # pc1 threatens gob1, but gob1 (1-square reach) does not threaten pc1
        pc1_reach = dict(pc1, Reach=1)
        gob1_two_sq = dict(gob1, Gx=4.0, Gy=2.0)
        reach_arrows = compute_combat_threat_arrows({"p1": pc1_reach, "m1": gob1_two_sq})
        self.assertEqual([(s, d) for s, d, *_ in reach_arrows], [("p1", "m1")])

        try:
            from PySide6.QtWidgets import QApplication

            _app = QApplication.instance() or QApplication([])
            scene = BattleMapScene()
            scene.place_someone(pc1)
            scene.place_someone(gob1)
            self.assertEqual(len(scene._target_lines), 0)

            scene.set_combat_state(True)
            # 2 threat arrows (p1->m1 and m1->p1), each consisting of 1 shaft line + 1 arrowhead polygon = 4 items
            self.assertEqual(len(scene._target_lines), 4)

            # Moving m1 out of range clears the red melee threat arrows
            scene.move_object("m1", 8.0, 8.0)
            self.assertEqual(len(scene._target_lines), 0)
        except ImportError:
            pass

    def test_elevation_corner_badge_style_and_rendering(self) -> None:
        self.assertIsNone(elevation_badge_style({"Elev": 0, "MoveMode": 0}))
        self.assertIsNone(elevation_badge_style({"MoveMode": 3}))
        self.assertEqual(
            elevation_badge_style({"Elev": 15, "MoveMode": 0}),
            ("15", "#000000", "#ffffff"),
        )
        self.assertEqual(
            elevation_badge_style({"Elev": -10, "MoveMode": 1}),
            ("-10", "#a0522d", "#ffffff"),
        )
        self.assertEqual(
            elevation_badge_style({"Elev": 20, "MoveMode": 2}),
            ("20", "#228b22", "#ffffff"),
        )
        self.assertEqual(
            elevation_badge_style({"Elev": 30, "MoveMode": 3}),
            ("30", "#00bfff", "#000000"),
        )
        self.assertEqual(
            elevation_badge_style({"Elev": -5, "MoveMode": 4}),
            ("-5", "#008080", "#ffffff"),
        )

        self.assertEqual(elevation_badge_font_size("T"), 8)
        self.assertEqual(elevation_badge_font_size("M"), 10)
        self.assertEqual(elevation_badge_font_size("L"), 12)

        try:
            from PySide6.QtGui import QImage, QPainter
            from PySide6.QtWidgets import QApplication, QStyleOptionGraphicsItem

            _app = QApplication.instance() or QApplication([])
            scene = BattleMapScene()
            tok = scene.place_someone(
                {
                    "ID": "e1",
                    "Name": "Wyvern",
                    "Gx": 1.0,
                    "Gy": 1.0,
                    "Size": "M",
                    "Color": "red",
                    "CreatureType": 1,
                    "Elev": 0,
                    "MoveMode": 0,
                }
            )

            def _corner_hex() -> tuple[int, str]:
                img = QImage(200, 200, QImage.Format.Format_ARGB32_Premultiplied)
                img.fill(0)
                p = QPainter(img)
                p.translate(75.0, 75.0)
                tok.paint(p, QStyleOptionGraphicsItem(), None)  # type: ignore[attr-defined]
                p.end()
                # Local (49, 1) -> top-right corner of 50x50 Medium token -> image (124, 76)
                c = img.pixelColor(124, 76)
                return c.alpha(), c.name()

            alpha_ground, _ = _corner_hex()
            self.assertEqual(alpha_ground, 0)

            for elev, mmode, expected_hex in [
                (20, 0, "#000000"),
                (20, 3, "#00bfff"),
                (15, 2, "#228b22"),
                (-10, 4, "#008080"),
                (-15, 1, "#a0522d"),
            ]:
                tok.update_data({"Elev": elev, "MoveMode": mmode})
                alpha, color_hex = _corner_hex()
                self.assertEqual(alpha, 255)
                self.assertEqual(color_hex, expected_hex)
        except ImportError:
            pass

    def test_hover_tooltip_target_distance(self) -> None:
        src = {
            "ID": "p1",
            "Name": "01_Valeros",
            "Gx": 0.0,
            "Gy": 0.0,
            "Size": "M",
            "Elev": 0,
            "Targets": ["Goblin #1"],
        }
        gob = {
            "ID": "m1",
            "Name": "Goblin #1",
            "Gx": 3.0,
            "Gy": 0.0,
            "Size": "M",
            "Elev": 0,
        }
        ogre = {
            "ID": "m2",
            "Name": "Ogre",
            "Gx": 3.0,
            "Gy": 0.0,
            "Size": "L",
            "Elev": 0,
        }
        wyv = {
            "ID": "m3",
            "Name": "Wyvern",
            "Gx": 3.0,
            "Gy": 0.0,
            "Size": "M",
            "Elev": 20,
        }
        hidden_gob = {
            "ID": "m4",
            "Name": "Assassin",
            "Gx": 2.0,
            "Gy": 0.0,
            "Size": "M",
            "Elev": 0,
            "Hidden": True,
        }

        # Pure distance + formatting checks
        self.assertEqual(compute_creature_pair_distance(src, gob), (3, 3, "2D"))
        self.assertEqual(format_target_distance(3, 3, "2D"), "15 ft (3 sq)")
        self.assertEqual(compute_creature_pair_distance(src, wyv), (5, 5, "3D"))
        self.assertEqual(format_target_distance(5, 5, "3D"), "25 ft (5 sq, 3D)")
        # Large Ogre occupying (3,0)-(4,1): nearest cell (3,0) is 3 sq (15 ft), center (4,1) is ~4 sq (20 ft)
        c_sq, n_sq, dim = compute_creature_pair_distance(src, ogre)
        self.assertEqual(dim, "2D")
        self.assertLess(n_sq, c_sq)
        self.assertEqual(
            format_target_distance(c_sq, n_sq, dim),
            f"{n_sq * 5} ft nearest / {c_sq * 5} ft center",
        )

        # Backwards compatibility: single-arg call has no distance
        tip_single_arg = build_token_tooltip(src)
        self.assertIn("Currently targeting: Goblin #1", tip_single_arg)
        self.assertNotIn("ft", tip_single_arg)

        # No target selected -> no distance line
        no_target_tip = build_token_tooltip(gob, creatures={"p1": dict(src, Targets=[]), "m1": gob})
        self.assertNotIn("Distance from", no_target_tip)
        self.assertNotIn("Currently targeting", no_target_tip)

        # Single 2D target: both attacker and target tooltips show distance
        cmap = {"p1": src, "m1": gob, "m2": ogre, "m3": wyv, "m4": hidden_gob}
        src_tip = build_token_tooltip(src, creatures=cmap, active_target_source_id="p1")
        self.assertIn("Currently targeting: Goblin #1 — 15 ft (3 sq)", src_tip)
        gob_tip = build_token_tooltip(gob, creatures=cmap, active_target_source_id="p1")
        self.assertIn("Distance from Valeros: 15 ft (3 sq)", gob_tip)

        # Reciprocal targeting does not duplicate the pair as an incoming "Distance from" line
        gob_recip = dict(gob, Targets=["01_Valeros"])
        recip_map = {"p1": src, "m1": gob_recip}
        src_recip_tip = build_token_tooltip(src, creatures=recip_map, active_target_source_id="p1")
        self.assertIn("Currently targeting: Goblin #1 — 15 ft (3 sq)", src_recip_tip)
        self.assertNotIn("Distance from Goblin #1", src_recip_tip)

        # Multiple targets including 3D and Large creature
        multi_src = dict(src, Targets=["Ogre", "Wyvern"])
        multi_tip = build_token_tooltip(multi_src, creatures=cmap, active_target_source_id="p1")
        self.assertIn("Currently targeting:\n", multi_tip)
        self.assertIn(f"Ogre — {n_sq * 5} ft nearest / {c_sq * 5} ft center", multi_tip)
        self.assertIn("Wyvern — 25 ft (5 sq, 3D)", multi_tip)

        # Hidden target distance is withheld for non-GM players, visible to GM
        hid_src = dict(src, Targets=["Assassin"])
        hid_map = {"p1": hid_src, "m4": hidden_gob}
        player_tip = build_token_tooltip(hid_src, creatures=hid_map, is_gm=False)
        self.assertIn("Currently targeting: Assassin", player_tip)
        self.assertNotIn("10 ft", player_tip)
        gm_tip = build_token_tooltip(hid_src, creatures=hid_map, is_gm=True)
        self.assertIn("Currently targeting: Assassin — 10 ft (2 sq)", gm_tip)

        # Headless Qt BattleMapScene live refresh on move, elevation change, and clear targets
        try:
            from PySide6.QtWidgets import QApplication

            _app = QApplication.instance() or QApplication([])
            scene = BattleMapScene()
            s_tok = scene.place_someone(dict(src))
            d_tok = scene.place_someone(dict(gob))
            self.assertIn("Currently targeting: Goblin #1 — 15 ft (3 sq)", s_tok.toolTip())
            self.assertIn("Distance from Valeros: 15 ft (3 sq)", d_tok.toolTip())

            scene.move_object("m1", 6.0, 0.0)
            self.assertIn("Currently targeting: Goblin #1 — 30 ft (6 sq)", s_tok.toolTip())
            self.assertIn("Distance from Valeros: 30 ft (6 sq)", d_tok.toolTip())

            scene.update_object_attributes("m1", {"Elev": 40})
            self.assertIn("Currently targeting: Goblin #1 — 50 ft (10 sq, 3D)", s_tok.toolTip())
            self.assertIn("Distance from Valeros: 50 ft (10 sq, 3D)", d_tok.toolTip())

            scene.update_object_attributes("p1", {"Targets": []})
            self.assertNotIn("Currently targeting", s_tok.toolTip())
            self.assertNotIn("Distance from", d_tok.toolTip())
        except ImportError:
            pass


if __name__ == "__main__":
    unittest.main()

