/// One job, one update and at most one retry (#667, #672, #696).
/// Each attempt names one immutable bundle. The store can finish a write
/// during a partition. A receipt means the store verified the whole bundle.
module Checkpoint {
  type State = {
    owner: int, online: bool, pending: Set[int], durable: Set[int],
    receipts: Set[int], published: int
  }

  pure val initial: State = {
    owner: 1, online: true, pending: Set(), durable: Set(),
    receipts: Set(), published: 0
  }

  // A lost reply leaves durable bytes. Resending the same attempt is
  // idempotent. The old request can still complete after reassignment.
  pure def deliver(s: State, e: int): Set[State] =
    if (not(s.durable.contains(e)))
      Set({ ...s, durable: s.durable.union(Set(e)) })
    else {
      val cleared = { ...s, pending: s.pending.exclude(Set(e)) }
      if (s.online)
        Set(cleared, { ...cleared, receipts: s.receipts.union(Set(e)) })
      else Set(cleared)
    }

  // Compare the attempt and publish in one atomic manifest operation.
  pure def commit(s: State, e: int): Set[State] =
    if (s.online and e == s.owner and s.receipts.contains(e))
      Set({ ...s, published: e })
    else Set()

  pure def Next(s: State): Set[State] =
    if (s.published != 0) Set(s)
    else {
      val send = if (s.online and not(s.receipts.contains(s.owner)))
        Set({ ...s, pending: s.pending.union(Set(s.owner)) })
        else Set()
      val retry = if (not(s.online) and s.owner == 1)
        Set({ ...s, owner: 2 }) else Set()
      Set({ ...s, online: not(s.online) })
        .union(send).union(retry)
        .union(s.pending.map(e => deliver(s, e)).flatten())
        .union(Set(1, 2).map(e => commit(s, e)).flatten())
    }

  pure def safe(s: State): bool = and {
    s.receipts.subseteq(s.durable),
    s.published == 0 or and {
      s.online, s.published == s.owner,
      s.durable.contains(s.published), s.receipts.contains(s.published),
    },
  }

  // Exhaust all successors, not a random trace. Running out of rounds
  // with a nonempty frontier is a failure, not a bounded success.
  run exhaustiveTest = {
    val graph = range(0, 16).foldl({ seen: Set(), todo: Set(initial) }, (g, _) => {
      val seen = g.seen.union(g.todo)
      val targets = g.todo.map(s => Next(s)).flatten()
      { seen: seen, todo: targets.exclude(seen) }
    })
    // From every state there must be a path to publication without
    // another change of owner. This does not assume the network heals.
    val done = graph.seen.filter(s => s.published != 0)
    val recoverable = range(0, 6).foldl(done, (good, _) =>
      good.union(graph.seen.exclude(good).filter(s =>
        Next(s).exists(t => t.owner == s.owner and good.contains(t)))))
    and {
      assert(graph.todo == Set()),
      assert(graph.seen.forall(s => safe(s))),
      assert(recoverable == graph.seen),
      // Exercise ordinary completion, a lost reply, and a replacement
      // writer competing with a receipt for the old attempt.
      assert(graph.seen.exists(s => s.published == 1)),
      assert(graph.seen.exists(s => and {
        s.owner == 1, s.online, s.durable == Set(1),
        s.pending == Set(), s.receipts == Set(),
      })),
      assert(graph.seen.exists(s => s.published == 2 and s.receipts == Set(1, 2))),
      assert(q::debug("distinct states", graph.seen.size()) > 0),
    }
  }
}
