defmodule BezgelorWorld.Quest.MoodooVoodooTest do
  @moduledoc """
  "Moodoo Voodoo" (6667, Darkloam Hollow; GitHub #2964, report 3472): the Mudcrawler Bones. A pile (30959) counts one
  to three by itself and flies to the player as a gold orb; a Garr or a Bonecaller leaves one or two to pick up. The
  Fetish's window and its use are in `BezgelorWorld.Quest.QuestAbilityLinksTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, KillDrops, MemoryStore}
  alias BezgelorWorld.Zone.Instance

  @quest 6667
  @world 51
  @hollow {1676.6, -958.8, -2239.5}
  @pile 30_959
  @bonecaller 30_242
  @ripjaw 31_846
  @bones 144

  setup do
    id = 96_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp bones_step do
    {:ok, info} = Info.get(@quest)
    Enum.find(info.objectives, &(&1.data == @bones))
  end

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp grants(packets) do
    for {:server_loot_grant, data} <- packets do
      {fields, _} =
        Enum.map_reduce(1..6, PacketReader.new(data), fn _, r ->
          {:ok, n, r} = PacketReader.read_bits(r, 32)
          {n, r}
        end)

      [owner, looter, loot_unit, type, item, amount] = fields

      %{
        owner: owner,
        looter: looter,
        loot_unit: loot_unit,
        type: type,
        item: item,
        amount: amount
      }
    end
  end

  test "a pile holds one to three bones, a kill leaves one or two" do
    draws = fn fun ->
      for r <- [0.0, 0.34, 0.5, 0.67, 0.999], uniq: true, do: fun.(fn -> r end)
    end

    assert Enum.sort(draws.(&KillDrops.collected_pieces(@pile, &1))) == [1, 2, 3]
    refute KillDrops.use_leaves?(bones_step(), @pile)

    for creature <- [@bonecaller, @ripjaw],
        do: assert(Enum.sort(draws.(&KillDrops.bags(bones_step(), creature, &1))) == [[1], [2]])

    assert KillDrops.collected_pieces(@bonecaller) == nil
  end

  test "a pile counts as it is collected and flies to the player, once", %{id: id} do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 888_000 + System.unique_integer([:positive]),
        scripts: []
      )

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0],
      checklist: %{},
      reset: nil
    })

    [pile | _] = creatures_of(zone, @pile, @hollow)
    unit = pile.entity.guid

    guid =
      enter(zone, connection(),
        id: id,
        position: pile.entity.position,
        character: [level: 8, faction_id: 167, race: 1]
      )

    collect_packets(300)

    Instance.activate_unit(zone, guid, unit)
    packets = collect_packets(4_500)

    assert [pieces, 0, 0, 0] = objectives(id)
    assert pieces in 1..3

    # LootItemType 6, VirtualItem. No unit has the grant's own id: the client would destroy that unit.
    assert [
             %{
               owner: ^unit,
               looter: ^guid,
               type: 6,
               item: @bones,
               amount: ^pieces,
               loot_unit: loot_unit
             }
           ] = grants(packets)

    refute loot_unit in [0, unit, guid]

    # The tracker moves first, then the orb flies.
    ops = Enum.map(packets, &elem(&1, 0))

    assert Enum.find_index(ops, &(&1 == :server_quest_objective_update)) <
             Enum.find_index(ops, &(&1 == :server_loot_grant))

    Instance.activate_unit(zone, guid, unit)
    assert grants(collect_packets(4_500)) == []
    assert objectives(id) == [pieces, 0, 0, 0]
  end
end
