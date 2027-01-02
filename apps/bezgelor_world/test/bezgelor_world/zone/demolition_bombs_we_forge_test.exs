defmodule BezgelorWorld.Zone.DemolitionBombsWeForgeTest do
  @moduledoc """
  Player report 4861 (GitHub #4409): in "DEMOLITION: The Bombs We Forge" (PathMission 1849, Exile Soldier,
  Celestion) the forges across the river could not be used.

  The mission (PathSoldierActivate 108) needs 5 of the ten Swordmaiden Forges (Creature2 33541) and has no
  mode, so its progress is a number. The forge's prerequisite 12298 asks the mission for the forge's own bit
  all the same: at the count of 3 (binary 11) the client shut the forges captured with 0 and 1, the two
  nearest across the river.

  Through the real Celestion zone: the beacon, the three forges of the east bank, then the two nearest across the river,
  each asked first whether the client offers it (`BezgelorWorld.ClientGate`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.{MemoryStore, Missions}
  alias BezgelorWorld.Quest.ChecklistIndex
  alias BezgelorWorld.Zone.Creatures

  @moduletag :path_missions

  @mission 1849
  @beacon 33_544
  @forge 33_541
  # Where report 4861 was filed (The Pools of Vitara).
  @reporter {2506.9, -920.1, -2786.8}
  # Celestion's WorldZone (path episode 256).
  @celestion 248
  @exile 167
  # The forges of the east bank stand east of x 2500, the two nearest across the river at 2371 and 2337.
  @east [2538.884, 2610.104, 2683.272]
  @west [2371.448, 2337.506]

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)
    %{id: id, completed: completed == 1, flags: flags}
  end

  defp await_mission do
    case mission_update(await_packet(:server_path_mission_update, 8_000)) do
      %{id: @mission} = update -> update
      _ -> await_mission()
    end
  end

  # (a used one has left)
  defp used?(zone, forge),
    do:
      zone
      |> Instance.creatures_in_range(forge.entity.position, 5.0)
      |> at(elem(forge.entity.position, 0)) == nil

  defp at(units, x), do: Enum.find(units, &(abs(elem(&1.entity.position, 0) - x) < 0.5))

  test "after three forges of the east bank the client offers the two nearest across the river, and they finish the mission" do
    id = 9_104_409
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: 51, instance_id: 810_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: @reporter,
        health: 100_000,
        character: [active_path: 0, world_zone_id: @celestion, faction_id: @exile, level: 21]
      )

    _ = collect_packets(300)

    beacon =
      zone
      |> Instance.creatures_in_range(@reporter, 60.0)
      |> Enum.find(&(&1.entity.creature_id == @beacon))

    forges =
      zone
      |> Instance.creatures_in_range(@reporter, 900.0)
      |> Enum.filter(&(&1.entity.creature_id == @forge))

    assert length(forges) == 10

    Instance.activate_unit(zone, guid, beacon.entity.guid, :plain)
    assert %{completed: false, flags: 0} = await_mission()

    for {x, count} <- Enum.with_index(@east ++ @west, 1) do
      # None of the ten is shut by the count, whichever the player goes to next.
      for forge <- forges, not used?(zone, forge), do: assert_offered(zone, guid, forge)

      forge = at(forges, x)
      Instance.player_moved(zone, guid, forge.entity.position, nil)
      Instance.activate_unit(zone, guid, forge.entity.guid, :cast)
      assert %{flags: ^count} = update = await_mission()
      assert update.completed == (count == 5)

      # A used forge blows up and goes (spell 36748, DespawnUnit after a second).
      gone? = fn ->
        zone |> Instance.creatures_in_range(forge.entity.position, 5.0) |> at(x) == nil
      end

      assert BezgelorWorld.TestHelpers.wait_until(gone?, 10_000)
    end

    assert MemoryStore.dump(id).missions[@mission].completed
  end

  test "no unit that asks a counted mission for its bit has one; a checklist mission's units keep theirs" do
    {:ok, defs, _} = Creatures.world_spawn_defs(51)

    index = fn creature ->
      for %{creature_id: ^creature} = d <- defs,
          do: Creatures.prepare_def(d)[:quest_checklist_idx]
    end

    assert index.(@forge) == List.duplicate(255, 10)

    # "DEMOLITION: Nanite Pylons" (1829) has a mode: one bit for each pylon.
    assert Enum.sort(index.(33_397)) == [0, 1, 2, 3]

    for mission <- Store.list(:path_missions),
        {_kind, target} <- [Missions.driver(mission)],
        creature <- ChecklistIndex.number_units(),
        Missions.targets?(target, creature),
        do:
          assert(
            Missions.style(mission) == :count,
            "mission #{mission.id} reads the bits of #{creature}"
          )
  end
end
