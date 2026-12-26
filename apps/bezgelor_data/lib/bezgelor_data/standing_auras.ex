defmodule BezgelorData.StandingAuras do
  @moduledoc """
  Units that carry an aura for as long as they stand: a Spell4 of the Aura cast method that never ends, whose telegraph
  and visual lie round the unit for everybody who sees it, also for a player who comes long after the unit was there.

  The client tables hold the aura and, in its name, the quest it was made for, but no column of Creature2 names it. Each entry says what links the two.

  `BezgelorProtocol.CreatureView` shows the aura with the unit, `BezgelorWorld.Zone.Hazards` strikes the players and
  player-owned units in it. Both name it by `cast_id/1`: to the client it is one cast that stays open.
  """

  import Bitwise

  @auras %{
    # Soulrot Canister ("Wilderrun - 2 - Q7907 - Soulrot Survivor - Soulrot Canister"): 69079 "Q7907 - Damage Aura", in the
    # client's texts "Soulrot Mist": a circle of 5 m (TelegraphDamage 10876), purple mist (VisualEffect 34137) and damage
    # every 500 ms. The canister's archived page lists it (https://datacube.nexus/#/creatures/12580). A retail recording shows
    # the red circle and the mist round every canister: https://www.youtube.com/watch?v=TgZX9iYvPZw&t=1641 (GitHub #3644).
    38_434 => 69_079
  }

  # Cast ids count up from 1 (`BezgelorWorld.Spell.Caster`); a unit id is unique and below this bit for a creature.
  @cast_bit 0x8000_0000

  @doc "Every entry: `%{creature_id => spell4_id}`."
  @spec all() :: %{pos_integer() => pos_integer()}
  def all, do: @auras

  @doc "The Spell4 id of the aura a Creature2 carries, or nil."
  @spec get(non_neg_integer() | nil) :: pos_integer() | nil
  def get(creature_id), do: Map.get(@auras, creature_id)

  @doc "The server's id of the cast that is the standing aura of unit `guid`."
  @spec cast_id(non_neg_integer()) :: pos_integer()
  def cast_id(guid), do: @cast_bit ||| (guid &&& 0x7FFF_FFFF)
end
