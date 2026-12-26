defmodule BezgelorWorld.PublicEvent.Rewards do
  @moduledoc """
  Rewards for public events and challenges. Neither the client tables nor
  NexusForever give them (the retail server's reward tables are unknown), so
  they are **designed** as a quest of a given Quest2Difficulty at the
  player's level, with the quest formulas the server already uses
  (`BezgelorWorld.Quest.Info`, NexusForever `GetRewardExperience` /
  `GetRewardMoney`):

      xp      = Quest2Difficulty.xpMultiplier x XpPerLevel[level].baseQuestXpPerLevel
      credits = level ^ GameFormula[530].datafloat0 x Quest2Difficulty.cashRewardMultiplier

  cut off to a whole number (a quest's credits are rounded; no source shows either for events).

  Public events, by reward tier: no medal (participation) as difficulty 2
  (half a normal quest), bronze 3 (a normal quest), silver 4, gold 5 (twice a
  normal quest). Challenges, by tier achieved: bronze 2, silver 3, gold 4.

  Experience goes out with ExpReason PublicEvent (17: the client's
  `CombatFloater.CodeEnumExpReason` order, counted from Load = 0 as Cheat = 1,
  KillCreature = 2 and Quest = 3 are).
  """

  alias BezgelorData.Store

  @exp_reason_public_event 17
  @credits 1

  @event_difficulty %{0 => 2, 1 => 3, 2 => 4, 3 => 5}
  @challenge_difficulty %{1 => 2, 2 => 3, 3 => 4}

  @doc "ExpReason PublicEvent."
  def exp_reason, do: @exp_reason_public_event

  @doc "Reward actions (`PlayerQuests.reward/2`) for a public event reward tier (0-3) at `level`."
  @spec for_event(0..3, pos_integer()) :: [tuple()]
  def for_event(tier, level), do: actions(Map.fetch!(@event_difficulty, tier), level)

  @doc "The experience of `for_event/2` alone."
  @spec experience(0..3, pos_integer()) :: [tuple()]
  def experience(tier, level), do: for({:xp, _, _} = xp <- for_event(tier, level), do: xp)

  @doc """
  An event's items and then its currencies, each summed up, as the client's loot chat tells them, a line each: "You receive [Lesser Runecrafting
  Bag]", "You receive 2250 Renown" at the end of Pikefall Expedition (https://www.youtube.com/watch?v=FvQvL8ZhxFo&t=492,
  where the money of the player stays what it was).
  """
  @spec told([tuple()]) :: [tuple()]
  def told(actions) do
    {currencies, others} = Enum.split_with(actions, &match?({:currency, _, _}, &1))

    sums =
      Enum.reduce(currencies, %{}, fn {_, type, amount}, sums ->
        Map.update(sums, type, amount, &(&1 + amount))
      end)

    Enum.map(others, fn
      {:item, id, count} -> {:event_item, id, count}
      other -> other
    end) ++ for({type, amount} <- Enum.sort(sums), do: {:event_currency, type, amount})
  end

  @doc "Reward actions for a challenge completed with `tier` tiers (1-3) at `level`; none for 0."
  @spec for_challenge(0..3, pos_integer()) :: [tuple()]
  def for_challenge(0, _level), do: []
  def for_challenge(tier, level), do: actions(Map.fetch!(@challenge_difficulty, min(tier, 3)), level)

  @doc "`{xp, credits}` of a quest of Quest2Difficulty `difficulty_id` at `level`."
  @spec quest_like(non_neg_integer(), pos_integer()) :: {non_neg_integer(), non_neg_integer()}
  def quest_like(difficulty_id, level) do
    level = max(level || 1, 1)

    with {:ok, difficulty} <- Store.get_quest2_difficulty(difficulty_id) do
      xp =
        case Store.get_xp_per_level(level) do
          {:ok, %{baseQuestXpPerLevel: base}} -> trunc(difficulty.xpMultiplier * base)
          _ -> 0
        end

      credits =
        case Store.get_game_formula(530) do
          {:ok, %{datafloat0: exponent}} -> trunc(:math.pow(level, exponent) * difficulty.cashRewardMultiplier)
          _ -> 0
        end

      {xp, credits}
    else
      _ -> {0, 0}
    end
  end

  # Gear (F5 loot: open-world drops near the level, usable by the class):
  # {chance of a quality-3 (good) item, chance it is quality 4 (excellent)
  # instead}, by tier.
  @event_gear %{0 => {0.0, 0.0}, 1 => {0.0, 0.0}, 2 => {0.25, 0.0}, 3 => {1.0, 0.2}}
  @challenge_gear %{0 => {0.0, 0.0}, 1 => {0.0, 0.0}, 2 => {0.25, 0.0}, 3 => {0.75, 0.1}}

  @doc """
  A gear item for the reward (`:event` or `:challenge`, by tier), from the
  loot framework's open-world gear (`BezgelorWorld.Loot.Roller.gear_item/5`):
  `[{:item, item_id, 1}]` or `[]`.
  """
  @spec loot(:event | :challenge, 0..3, pos_integer(), BezgelorData.Loot.looter(), (-> float())) :: [tuple()]
  def loot(kind, tier, level, looter, rand \\ &:rand.uniform/0) do
    {p, upgrade} = Map.get(if(kind == :event, do: @event_gear, else: @challenge_gear), min(tier, 3), {0.0, 0.0})

    if p > 0 and rand.() < p,
      do: gear(if(rand.() < upgrade, do: 4, else: 3), level, looter, rand),
      else: []
  end

  @doc "The reward actions of an event's own `end_reward` list (`PublicEvent.Definitions`)."
  @spec own([tuple()], pos_integer(), BezgelorData.Loot.looter(), (-> float())) :: [tuple()]
  def own(rewards, level, looter, rand) do
    Enum.flat_map(rewards, fn
      {:gear, quality} -> gear(quality, level, looter, rand)
      other -> [other]
    end)
  end

  defp gear(quality, level, looter, rand) do
    profile = %BezgelorWorld.Loot.Profile{level: max(level || 1, 1)}

    case BezgelorWorld.Loot.Roller.gear_item(profile, quality, BezgelorWorld.Loot.Config.get(), List.wrap(looter), rand) do
      %{id: id} -> [{:item, id, 1}]
      _ -> []
    end
  rescue
    _ -> []
  end

  defp actions(difficulty_id, level) do
    {xp, credits} = quest_like(difficulty_id, level)

    if(xp > 0, do: [{:xp, xp, @exp_reason_public_event}], else: []) ++
      if(credits > 0, do: [{:currency, @credits, credits}], else: [])
  end
end
