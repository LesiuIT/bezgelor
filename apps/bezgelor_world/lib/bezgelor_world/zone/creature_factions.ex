defmodule BezgelorWorld.Zone.CreatureFactions do
  @moduledoc """
  A creature under a timed FactionSet aura (Spell4Effects effectType 9, `faction_set` of
  `Spell.AuraEffects`) is of that Faction2 while the aura lasts: a turret short-circuited in Turret Short
  Circuit (29225) is an Exile's (171) for 15 s, a creature caught by the Capture Device (36212) is Friendly
  To All (219) for 30 s. Players have it from their auras (`Zone.PlayerAuras.faction/1`).

  Its viewers get ServerEntityFaction as it turns and as it turns back, and a player it is not hostile to any
  more leaves its threat list; with nobody left on it, it stops fighting where it stands
  (`CreatureCombat.stand_down/2`). The zone keeps the units turned in `state.aura_factions`, `%{guid => what
  the unit had}`, so a zone with none has nothing to do on its tick.

  A row with no duration is left to the quest that uses it, and a unit a kill step turned
  (`Zone.QuestFoes`) keeps that side.
  """

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityFaction}
  alias BezgelorWorld.{CreatureViewers, Faction}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @doc "An aura with a FactionSet landed on creature `guid`. `player_unit` gives a player guid's spell unit, or nil."
  @spec aura_applied(
          map(),
          non_neg_integer(),
          map(),
          (non_neg_integer() -> map() | nil),
          integer()
        ) :: map()
  def aura_applied(state, guid, %{faction_set: faction}, player_unit, now)
      when is_integer(faction) do
    case state.zone_creatures.creatures[guid] do
      %{turned_from: _} ->
        state

      %{} = c ->
        if set_faction(c) == faction,
          do: turn(state, guid, c, faction, player_unit, now),
          else: state

      nil ->
        state
    end
  end

  def aura_applied(state, _guid, _aura, _player_unit, _now), do: state

  @doc "Units whose aura ended (its time, a removal, their death) take their own faction back."
  @spec tick(map()) :: map()
  def tick(%{aura_factions: turned} = state) when map_size(turned) > 0 do
    for {guid, from} <- turned, reduce: state do
      state ->
        case state.zone_creatures.creatures[guid] do
          nil ->
            forget(state, guid)

          c ->
            if set_faction(c), do: state, else: state |> put_factions(guid, from) |> forget(guid)
        end
    end
  end

  def tick(state), do: state

  # The faction the creature's timed auras set, or nil. (`expires_at` nil: a row with no duration.)
  defp set_faction(c) do
    c
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find_value(&if(is_integer(&1[:expires_at]), do: &1[:faction_set]))
  end

  defp turn(state, guid, c, faction, player_unit, now) do
    spawn_def = Map.get(c, :spawn_def) || %{}

    from = %{
      faction1: spawn_def[:faction1],
      faction2: spawn_def[:faction2],
      entity: c.entity.faction
    }

    turned = Map.get(state, :aura_factions, %{})

    state
    |> put_factions(guid, %{faction1: faction, faction2: faction, entity: faction})
    |> Map.put(:aura_factions, Map.put_new(turned, guid, from))
    |> drop_friends(guid, player_unit, now)
  end

  defp forget(state, guid), do: Map.update!(state, :aura_factions, &Map.delete(&1, guid))

  defp put_factions(state, guid, %{faction1: faction1, faction2: faction2, entity: faction}) do
    cs =
      Creatures.update(state.zone_creatures, guid, fn c ->
        spawn_def =
          Map.merge(Map.get(c, :spawn_def) || %{}, %{faction1: faction1, faction2: faction2})

        c |> Map.put(:spawn_def, spawn_def) |> Map.put(:entity, %{c.entity | faction: faction})
      end)

    {shown, _} = ServerEntityCreate.creature_factions(cs.creatures[guid])
    show(guid, shown)
    %{state | zone_creatures: cs}
  end

  defp show(guid, faction) do
    {:ok, writer} =
      ServerEntityFaction.write(
        %ServerEntityFaction{unit_id: guid, faction: faction},
        PacketWriter.new()
      )

    data = PacketWriter.to_binary(writer)

    for pid <- CreatureViewers.viewers(guid),
        do: Connection.send_packet(pid, ServerEntityFaction.opcode(), data)

    :ok
  end

  defp drop_friends(state, guid, player_unit, now) do
    cs =
      Creatures.update(state.zone_creatures, guid, fn
        %{ai: %{state: :combat, threat_table: threat}} = c ->
          unit = Unit.from_creature(c)
          foes = Map.filter(threat, fn {foe, _} -> foe?(player_unit.(foe), unit) end)

          if foes == %{},
            do: CreatureCombat.stand_down(c, now),
            else: put_in(c.ai.threat_table, foes)

        c ->
          c
      end)

    %{state | zone_creatures: cs}
  end

  # (a unit that is no player here, such as a pet, goes with its owner's fight: not a foe of its own)
  defp foe?(nil, _creature), do: false
  defp foe?(player, creature), do: Faction.units_hostile?(player, creature)
end
