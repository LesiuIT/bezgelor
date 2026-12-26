defmodule BezgelorWorld.Scripts.WhatGoesUp do
  @moduledoc """
  "What Goes Up..." (Quest2 7414, Malgrave, Scourwind Peak, both factions; GitHub #2561): "Watch him take the
  plunge, then follow him". As a recording of the retail quest shows it ([Kirsti, Let's Play WildStar, Part 118,
  2015](https://www.youtube.com/watch?v=Ck4NUoXCSH4&t=529)); docs/design/designed-values.md, "What Goes Up...:
  the leap from Scourwind Peak".

    * **Whirlygig's leap.** As the player accepts, Whirlygig (Creature2 43059) says that they can get to the jump, runs
      to the rock at the start of the client's Spline2 12991, stands there, goes on along that spline to the edge
      ("Follow meeeee!"), stands on it with his arms going round, leaps and is gone. The player sees a Whirlygig of
      their own do it, and the one who gives the quest is out of their view until they have leapt too or dropped the
      quest: he stays for everybody else.
    * **The player's leap** (QuestObjective 13779, a VirtualCollect of item 4284 that no unit gives). The step is done
      as the player has fallen from the edge (WorldLocation2 28774) to the height where Spline2 20031 starts, 23 m
      under it. There a whirl of wind takes them, off any mount: the vehicle "Freefall - Q7414" (58809,
      `vehicle_routes.json`), which spirals down that spline in 25.6 s to Area 77 and sets them down unhurt beside what
      is left of Whirlygig (43061, and his body 43062).

  Only a player with the step open is taken: anybody else falls as from any other height.
  """
  use BezgelorWorld.Script, map: [1061], objectives: [13_779]

  alias BezgelorWorld.Script.Context

  @quest 7414
  @objective 13_779
  @accepted 1

  # -- the player's leap

  @freefall 58_809
  # Under the edge: within the client's own radius of the peak's top (WorldLocation2 28176) of the step's marker
  # (28774), between the height the vehicle's spline starts at and well over the desert (terrain -640 to -665).
  @edge {1786.082, 3146.676}
  @reach 46.127
  @caught_below -414.0
  @desert -600.0

  # -- Whirlygig's leap (times in ms from the accept, read from the recording at 5 to 12 frames a second)

  @whirlygig 43_059
  # He is asked for the quest where he stands; one who took it elsewhere (a shared quest) sees no leap.
  @giver_range 30.0

  @to_the_jump 396_785
  @follow_me 396_786

  # The nodes of Spline2 12991 he passes: the rock (its numbered node), the way along the edge, the edge, the leap.
  @rock {1826.9, -382.8, 3158.9}
  @along [
    {1821.2, -383.3, 3156.0},
    {1814.7, -385.0, 3151.7},
    {1810.5, -386.4, 3149.1},
    {1808.6, -385.7, 3147.4},
    {1805.5, -385.2, 3147.2}
  ]
  @leap [{1802.7, -387.1, 3147.8}, {1800.0, -392.0, 3147.0}]

  @scene [
    {200, :to_the_jump},
    {400, :hide_giver},
    {800, :to_the_rock},
    {4_000, :to_the_edge},
    {5_900, :follow_me},
    {6_300, :arms},
    {8_700, :leap},
    {10_900, :gone}
  ]
  @run_to_rock_ms 2_500
  @run_to_edge_ms 2_300
  @leap_ms 1_300

  # Emotes row of the arms that go round on the edge.
  @arms 314

  @impl true
  def update(_elapsed_ms, ctx) do
    for guid <- Context.players_on_quests(ctx, [@quest]),
        Context.quest_state(ctx, guid, @quest) == @accepted,
        Context.riding(ctx, guid) == nil,
        %{alive?: true, arriving?: false, position: position} <- [Context.player(ctx, guid)],
        falling?(position),
        action <- [{:ride_route, guid, @freefall}, {:advance_objective, guid, @objective, 1}],
        do: action
  end

  @doc "Is `position` in the air under the edge of the peak, where the whirl takes who leaps?"
  @spec falling?({number(), number(), number()}) :: boolean()
  def falling?({x, y, z}) do
    {ex, ez} = @edge
    y <= @caught_below and y >= @desert and :math.sqrt((x - ex) ** 2 + (z - ez) ** 2) <= @reach
  end

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, @accepted, old, ctx) when old != @accepted do
    with %{position: at} <- Context.player(ctx, player),
         %{} = giver <- giver(ctx, at) do
      {yaw, _, _} = giver.rotation || {0.0, 0.0, 0.0}

      [
        {:spawn, @whirlygig, giver.position,
         only_for: player, tag: {:leaper, player}, yaw: yaw, keep_height: true},
        {:set_flags, leaper(player), %{passive: true, invulnerable: true, stationary: true}}
        | for(
            {ms, step} <- @scene,
            do: {:timer, {step, player}, ms, %{player: player, giver: giver.guid}}
          )
      ]
    else
      _ -> :ok
    end
  end

  # The step is done, or the quest dropped: whoever stands on the peak again finds him there.
  def on_quest_state_change(%{guid: player}, @quest, new, @accepted, ctx) when new != @accepted do
    # (once he has leapt himself: the player can be quicker than he is)
    if Context.spawned(ctx, {:leaper, player}) == [] or new == nil,
      do: over(ctx, player),
      else: :ok
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: over(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_timer({:to_the_jump, _}, %{player: player}, _ctx),
    do: [{:say, leaper(player), {:text_id, @to_the_jump}}]

  def on_timer({:hide_giver, _}, %{player: player, giver: giver}, _ctx),
    do: [{:hide_from, player, giver}]

  def on_timer({:to_the_rock, _}, %{player: player, giver: giver}, ctx) do
    case Context.creature(ctx, giver) do
      %{position: from} -> [{:pose, leaper(player), run([from, @rock], @run_to_rock_ms)}]
      _ -> []
    end
  end

  def on_timer({:to_the_edge, _}, %{player: player}, _ctx),
    do: [{:pose, leaper(player), run([@rock | @along], @run_to_edge_ms)}]

  def on_timer({:follow_me, _}, %{player: player}, _ctx),
    do: [{:say, leaper(player), {:text_id, @follow_me}}]

  def on_timer({:arms, _}, %{player: player}, _ctx),
    do: [{:emote, leaper(player), @arms, :silent}]

  def on_timer({:leap, _}, %{player: player}, _ctx),
    do: [{:pose, leaper(player), run([List.last(@along) | @leap], @leap_ms)}]

  def on_timer({:gone, _}, %{player: player}, ctx) do
    if Context.quest_state(ctx, player, @quest) == @accepted,
      do: [{:despawn, leaper(player)}],
      else: over(ctx, player)
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- helpers

  defp leaper(player), do: {:spawned, {:leaper, player}}

  defp giver(ctx, at) do
    ctx
    |> Context.creatures(@whirlygig)
    |> Enum.filter(&(&1.alive? and Context.distance(&1.position, at) <= @giver_range))
    # (not the one another player sees leap)
    |> Enum.reject(&(&1.guid in leapers(ctx)))
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
  end

  defp leapers(ctx),
    do: ctx |> Context.players() |> Enum.flat_map(&Context.spawned(ctx, {:leaper, &1.guid}))

  defp over(ctx, player) do
    for({_ms, step} <- @scene, do: {:cancel_timer, {step, player}}) ++
      [{:despawn, leaper(player)}] ++
      for(
        %{guid: guid} <- Context.creatures(ctx, @whirlygig),
        Context.hidden_from?(ctx, player, guid),
        do: {:show_to, player, guid}
      )
  end

  # A run through `points` in `ms`, at one speed, each point looked at from the one before.
  defp run(points, ms) do
    legs =
      points
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.map(fn [a, b] -> Context.distance(a, b) end)

    length = Enum.sum(legs)
    ats = Enum.scan([0.0 | legs], &+/2)
    looks = tl(points) ++ [beyond(points)]

    for {{at, point}, look} <- points |> then(&Enum.zip(ats, &1)) |> Enum.zip(looks),
        do: {round(at / length * ms), point, level(look, point)}
  end

  # A point straight on from the last one, so he keeps the way he ran.
  defp beyond(points) do
    [{ax, _, az}, {bx, by, bz}] = Enum.take(points, -2)
    {2 * bx - ax, by, 2 * bz - az}
  end

  defp level({x, _, z}, {_, y, _}), do: {x, y, z}
end
