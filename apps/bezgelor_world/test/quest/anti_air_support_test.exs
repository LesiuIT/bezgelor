defmodule BezgelorWorld.Quest.AntiAirSupportTest do
  @moduledoc """
  "Anti-Air Support" (Quest2 4761, Galeras) and the mortar strike before it (4759, step 6575): the scene the players of
  production report 3109 missed. `BezgelorWorld.Scripts.AntiAirSupport` runs it as two recordings of the live game show it.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The first load of world 51 on a loaded machine (`load_timeout`), and a ship's round of 32 s.
  @moduletag timeout: 300_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Scripts.AntiAirSupport

  @support 4759
  @quest 4761
  @bronson 19_654
  @bronson_at {4587.391, -794.392, -2466.042}
  # On the wall, 16 m from him, and beside him.
  @away {4589.3, -793.9, -2450.0}
  @beside {4588.5, -793.9, -2457.0}
  @console 19_709
  @before 21_012
  @after_gun 22_308
  @gun_at {4598.11, -793.98, -2470.09}
  @ship 20_431
  @mortar 35_698
  @shell 38_231
  @flak 28_712

  setup do
    id = 87_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 877_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [
          {:map, :all, AntiAirSupport, nil},
          {:creature, [@bronson], AntiAirSupport.Strike, nil},
          {:creature, [@ship], AntiAirSupport.Attackship, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  describe "the mortar strike" do
    test "falls as the player comes up to Bronson, and does the step", %{id: id, zone: zone} do
      save(id, @support, 1, [1, 1, 0, 0])
      guid = come(zone, id, @away)
      Process.sleep(600)
      assert casts(zone, @shell) == 0, "nothing falls while the player is away"

      step(zone, guid, @beside)
      assert_action(zone, {:cast, {:spawned, :mortar}, @shell, _}, 2_000)
      started = System.monotonic_time(:millisecond)
      assert [%{}] = creatures_of(zone, @mortar, @bronson_at, 2.0)
      assert objectives(id, @support) == [1, 1, 0, 0]

      assert eventually(fn -> objectives(id, @support) == [1, 1, 1, 0] end, 6_000)
      assert System.monotonic_time(:millisecond) - started > 2_500
      assert_action(zone, {:say, _, {:text_id, 165_401}}, 500)

      assert eventually(fn -> creatures_of(zone, @mortar, @bronson_at, 2.0) == [] end, 5_000)
      step(zone, guid, @away)
      Process.sleep(600)
      step(zone, guid, @beside)
      Process.sleep(600)
      assert casts(zone, @shell) == 1, "once the step is done nothing falls"
      assert script_errors(zone) == []
    end

    test "waits for the step, and one shell serves two players", %{id: id, zone: zone} do
      save(id, @support, 1, [1, 0, 0, 0])
      come(zone, id, @beside)
      Process.sleep(600)
      assert casts(zone, @shell) == 0, "the gate and the generator come first"

      [first, second] = for _ <- 1..2, do: another()
      for player <- [first, second], do: save(player, @support, 1, [1, 1, 0, 0])
      come(zone, first, @beside)
      assert_action(zone, {:cast, {:spawned, :mortar}, @shell, _}, 2_000)
      come(zone, second, @beside)

      for player <- [first, second],
          do: assert(eventually(fn -> objectives(player, @support) == [1, 1, 1, 0] end, 6_000))

      assert casts(zone, @shell) == 1
      assert objectives(id, @support) == [1, 0, 0, 0]
    end
  end

  describe "the console" do
    test "the panel comes with the use, the quest is achieved two seconds later", %{
      id: id,
      zone: zone
    } do
      save(id, @quest, 1, [0, 0])
      guid = come(zone, id, @beside)
      [before] = creatures_of(zone, @before, @gun_at, 1.0)
      [later] = creatures_of(zone, @after_gun, @gun_at, 1.0)
      assert later.entity.guid in unseen(zone, guid)
      refute before.entity.guid in unseen(zone, guid)

      arm(zone, guid)
      assert_receive {:sent, :server_story_panel_custom_show, _, _}, 5_000
      used = System.monotonic_time(:millisecond)
      assert objectives(id, @quest) == [1, 0], "the hidden step does not come with the use"
      refute before.entity.guid in unseen(zone, guid)

      assert eventually(fn -> objectives(id, @quest) == [1, 1] end, 4_000)
      assert_in_delta System.monotonic_time(:millisecond) - used, 2_000, 700
      assert quest(id, @quest)[:state] == 2

      assert eventually(fn -> before.entity.guid in unseen(zone, guid) end, 2_000)
      refute later.entity.guid in unseen(zone, guid)
    end

    test "each player arms it for themselves", %{id: id, zone: zone} do
      other = another()
      for player <- [id, other], do: save(player, @quest, 1, [0, 0])
      one = come(zone, id, @beside)
      two = come(zone, other, @beside)

      arm(zone, one)
      assert eventually(fn -> objectives(id, @quest) == [1, 1] end, 5_000)
      assert objectives(other, @quest) == [0, 0]
      arm(zone, two)
      assert eventually(fn -> objectives(other, @quest) == [1, 1] end, 5_000)
    end

    test "who left between the two steps has the quest achieved on coming back", %{
      id: id,
      zone: zone
    } do
      save(id, @quest, 1, [1, 0])
      come(zone, id, @away)
      assert eventually(fn -> objectives(id, @quest) == [1, 1] end, 5_000)
    end

    test "the hidden step is the script's, so it does not finish by itself" do
      {:ok, info} = Info.get(@quest)
      assert [_, hidden] = info.objectives
      assert Info.hidden?(hidden)
      refute Info.undriven?(hidden)
    end
  end

  describe "the cannon" do
    test "fires six shots at a passing ship, which burns, for who has done the quest", %{
      id: id,
      zone: zone
    } do
      save(id, @quest, 3, [1, 1])
      conn = connection()
      enter(zone, conn, id: id, position: @beside, character: [level: 15])
      other = another()
      save(other, @quest, 1, [0, 0])
      {:ok, heard} = Agent.start_link(fn -> [] end)
      listener = spawn_link(fn -> listen(heard) end)
      enter(zone, listener, id: other, position: @beside, character: [level: 15])
      # (a real connection has the ships once they come within 500 m)
      ships = creatures_of(zone, @ship, @gun_at, 20_000.0)
      assert length(ships) == 2

      for %{entity: %{guid: ship}, spawn_def: %{far_view: true}} <- ships,
          pid <- [conn, listener],
          do: CreatureViewers.add(ship, pid)

      # One of the two rounds has its mark within 32 s.
      assert_action(zone, {:cast, {:creature_id, @after_gun}, @flak, _}, 40_000)
      [ship | _] = for {_, {:cast, _, @flak, ship}} <- actions(zone), do: ship
      assert %{entity: %{creature_id: @ship}} = Instance.get_creature(zone, ship)

      assert_receive {:sent, :server_spell_visual_list_add, <<3::little-32, _::binary>> = flames,
                      _}

      assert effects(flames) == [{ship, 11_606}, {ship, 11_607}, {ship, 11_608}]

      shots = fn ->
        for %{action: {:cast, _, @flak, ^ship}, at: at} <- Instance.scripts(zone, :log), do: at
      end

      assert eventually(fn -> length(shots.()) >= 6 end, 8_000)
      Process.sleep(1_500)
      times = Enum.sort(shots.())
      assert length(times) == 6

      for [a, b] <- Enum.chunk_every(times, 2, 1, :discard),
          do: assert_in_delta(b - a, 1_000, 300)

      assert_received {:sent, :server_spell_visual_list_add, <<1::little-32, _::binary>> = burst,
                       _}

      assert effects(burst) == [{ship, 10_973}]
      refute Enum.any?(Agent.get(heard, & &1), fn {unit, _effect} -> unit == ship end)
      assert script_errors(zone) == []
    end

    test "rests while nobody near has done the quest", %{id: id, zone: zone} do
      save(id, @quest, 1, [0, 0])
      come(zone, id, @beside)
      trigger(zone, "Attackship", :on_timer, [:in_sight, nil])
      Process.sleep(1_500)
      assert casts(zone, @flak) == 0
    end
  end

  test "the scripts are bound" do
    registry = BezgelorWorld.Script.Registry
    assert {AntiAirSupport, nil} in registry.lookup(:map, 51)
    assert [{AntiAirSupport.Strike, _}] = registry.lookup(:creature, @bronson)
    assert [{AntiAirSupport.Attackship, _}] = registry.lookup(:creature, @ship)
    assert registry.owned_objective?(7821)
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp another do
    id = 88_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp come(zone, id, position),
    do: enter(zone, connection(), id: id, position: position, character: [level: 15])

  defp step(zone, guid, position), do: Instance.player_moved(zone, guid, position, nil)

  defp arm(zone, guid) do
    [console] = creatures_of(zone, @console, @bronson_at, 5.0)
    Instance.activate_unit(zone, guid, console.entity.guid)
  end

  defp quest(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp objectives(id, quest), do: quest(id, quest)[:objectives]

  # The units kept from a player by their quest log.
  defp unseen({world_id, instance_id}, guid) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))
    Map.get(state.player_info[guid], :gated_units) || MapSet.new()
  end

  # ServerSpellVisualListAdd: each effect's unit and VisualEffect (then two rows of 17 bits, one of 32 and a position).
  defp effects(data) do
    {:ok, count, reader} = PacketReader.read_uint32(PacketReader.new(data))

    {found, _} =
      Enum.map_reduce(1..count//1, reader, fn _, reader ->
        {:ok, _handle, reader} = PacketReader.read_bits(reader, 32)
        {:ok, unit, reader} = PacketReader.read_bits(reader, 32)
        {:ok, effect, reader} = PacketReader.read_bits(reader, 17)
        {:ok, _, reader} = PacketReader.read_bits(reader, 34)
        {:ok, _, reader} = PacketReader.read_bits(reader, 64)
        {:ok, _, reader} = PacketReader.read_bits(reader, 64)
        {{unit, effect}, reader}
      end)

    found
  end

  # A connection that notes the visual effects it is sent.
  defp listen(heard) do
    receive do
      {:"$gen_cast", {:send_packet, :server_spell_visual_list_add, data}} ->
        Agent.update(heard, &(effects(data) ++ &1))

      _ ->
        :ok
    end

    listen(heard)
  end

  defp casts(zone, spell),
    do: Enum.count(actions(zone), fn {_, a} -> match?({:cast, _, ^spell, _}, a) end)
end
