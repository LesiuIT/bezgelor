defmodule BezgelorWorld.Quest.SoulrotSurvivorTest do
  @moduledoc """
  "Soulrot Survivor" (7907, Wilderrun, Kel Ulgar; GitHub #3644): Soulrot Canisters (38434) stand in a mist that hurts
  who comes near, and are destroyed with Lopp Grenades (Spell4 69084, 12 m) from outside it.

  Player report 3997: nothing shows round the canisters. In a retail recording each stands in a red circle with purple
  mist (https://www.youtube.com/watch?v=TgZX9iYvPZw&t=1641), Spell4 69079 "Q7907 - Damage Aura", and there is no
  interaction prompt; the grenade is on the quest tracker with the T key.
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  import BezgelorWorld.ScriptCase,
    only: [start_zone: 1, connection: 0, enter: 3, collect_packets: 1, collect_packets_for: 1, eventually: 2]

  alias BezgelorData.{StandingAuras, Store}
  alias BezgelorProtocol.{CreatureView, PacketWriter, ServerMessages}
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Handler.QuestHandler.CastObjectiveAbility
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @quest 7907
  @objective 14_193
  @canister 38_434
  @aura 69_079
  @circle 10_876
  @grenade 69_084
  @osun 691
  @spot {3304.698, -660.0826, -4086.926}

  setup do
    character = System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)

    MemoryStore.save_quest(character, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 2,
      objectives: [0],
      reset: nil
    })

    {world, 1} = zone = start_zone(scripts: [])
    canister = spawn_creature(world, @spot, creature_id: @canister, faction: @osun, level: 38, health: 1_000)
    %{character: character, zone: zone, canister: canister}
  end

  test "the data: the canister's aura is the quest's Soulrot Mist, a 5 m circle that ticks every 500 ms" do
    assert StandingAuras.get(@canister) == @aura
    assert [%{id: @circle, param00: 5.0}] = Store.get_spell4_telegraphs(@aura)
    assert Enum.any?(Store.get_spell4_effects(@aura), &(&1.effectType == 8 and &1.tickTime == 500))
  end

  test "the grenade is on the quest tracker", %{character: character} do
    log = QuestLog.new([%{id: @quest, state: QuestLog.state(:accepted), objectives: [0]}])
    assert MapSet.member?(Abilities.wanted(log), {@grenade, @objective})
    assert MemoryStore.dump(character).quests[@quest].objectives == [0]
  end

  test "who comes to see a canister is shown its circle, which is never finished", ctx do
    packets = view_packets(ctx)
    cast = StandingAuras.cast_id(ctx.canister)
    ops = Enum.map(packets, &elem(&1, 0))

    assert [:server_spell_finish, :server_spell_start, :server_spell_go] = Enum.take(ops, -3)
    assert hd(ops) == :server_entity_create

    start = ServerMessages.decode(:server_spell_start, packets[:server_spell_start])
    assert %{cast_id: ^cast, spell4_id: @aura, caster_id: caster} = start
    assert caster == ctx.canister
    assert [%{telegraph_id: @circle, unit_id: ^caster}] = start.telegraphs
  end

  test "a dead canister shows none", ctx do
    :ok = Instance.update_creature(ctx.zone, ctx.canister, &%{&1 | ai: %{&1.ai | state: :dead}})
    refute Keyword.has_key?(view_packets(ctx), :server_spell_start)
  end

  test "the mist hurts who stands in it, every 500 ms", ctx do
    player = player(ctx, 3.0)
    full = health(ctx, player)
    packets = collect_packets_for(1_900)
    left = health(ctx, player)
    assert left < full

    # Its ticks are Gos of the cast the client knows: nothing starts, nothing ends.
    cast = StandingAuras.cast_id(ctx.canister)
    gos = for {:server_spell_go, <<^cast::little-32, _::bits>>} <- packets, do: :go
    # (1.9 s hold four ticks; one more can have waited in the mailbox, and a busy machine drops some)
    assert length(gos) in 2..5
    refute Enum.any?(packets, &(elem(&1, 0) in [:server_spell_start, :server_spell_finish]))
  end

  test "outside the circle nobody is hurt", ctx do
    player = player(ctx, 7.0)
    full = health(ctx, player)
    packets = collect_packets_for(1_500)
    assert health(ctx, player) == full
    refute Keyword.has_key?(packets, :server_spell_go)
  end

  test "a grenade from outside the circle counts at once; the canister goes with the blast, 1.2 s on", ctx do
    player = player(ctx, 9.0)
    throw_grenade(ctx, player)
    assert eventually(fn -> objectives(ctx) == [1] end, 5_000)

    # It still stands while the grenade flies ...
    refute destroyed?(collect_packets_for(700), ctx.canister)
    # ... and goes for everybody.
    assert destroyed?(collect_packets_for(1_500), ctx.canister)
    assert Instance.creatures_in_range(ctx.zone, @spot, 5.0) == []
  end

  test "Kiyai and Andro sit in boxes on the Ulgar Skybridge" do
    spawns = DesignedSpawns.for_world(22)

    for lopp <- [37_927, 37_928] do
      at = Enum.find(spawns, &(&1.creature_id == lopp and near?(&1.position, [3260.0, -706.5, -4158.0], 10.0)))
      assert at, "no #{lopp} on the bridge"
      assert Enum.any?(spawns, &(&1.creature_id == 40_511 and near?(&1.position, at.position, 0.5)))
    end
  end

  defp near?([x, y, z], [a, b, c], reach), do: :math.sqrt((x - a) ** 2 + (y - b) ** 2 + (z - c) ** 2) <= reach

  defp view_packets(ctx) do
    [creature] = Instance.creatures_in_range(ctx.zone, @spot, 5.0, true)
    creature |> Creatures.view_state() |> CreatureView.packets_for()
  end

  # An Exile of level 38, `metres` from the canister.
  defp player(ctx, metres) do
    {x, y, z} = @spot
    conn = connection()
    row = [class: 1, level: 38, faction_id: 167]
    player = enter(ctx.zone, conn, id: ctx.character, position: {x + metres, y, z}, character: row)
    view(ctx.canister, conn)
    collect_packets(100)
    player
  end

  defp throw_grenade(%{zone: {world, 1}, canister: canister}, player) do
    {x, y, z} = @spot

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(17)
      |> PacketWriter.write_bits(@grenade, 18)
      |> PacketWriter.write_uint32(canister)
      |> PacketWriter.write_float32(x)
      |> PacketWriter.write_float32(y)
      |> PacketWriter.write_float32(z)
      |> PacketWriter.to_binary()

    session = %{world_id: world, instance_id: 1, entity_guid: player}
    assert {:ok, _} = CastObjectiveAbility.handle(payload, %{session_data: session})
  end

  defp health(ctx, player) do
    {:ok, %{health: health}} = Instance.get_entity(ctx.zone, player)
    health
  end

  defp objectives(ctx), do: MemoryStore.dump(ctx.character).quests[@quest].objectives

  defp destroyed?(packets, unit) do
    Enum.any?(packets, fn
      {:server_entity_destroy, <<^unit::little-32, _::binary>>} -> true
      _ -> false
    end)
  end
end
