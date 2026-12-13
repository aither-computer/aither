// Native-only pipe adapter for the Bend 2.0.37 measurement (#69).
// A frame is a little-endian byte count followed by packed U32 words.
// The helper thread owns its buffer. Only the event loop touches e.mem.
#if __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error "The worker experiment requires a little-endian host"
#endif

static int pipe_transfer(char *p, size_t left, bool send_data) {
  while (left) {
    ssize_t n = send_data ? write(STDOUT_FILENO, p, left)
                          : read(STDIN_FILENO, p, left);
    if (n < 0 && errno == EINTR) continue;
    if (n < 0) return errno;
    if (n == 0) return EPIPE;
    p += n;
    left -= n;
  }
  return 0;
}

static void pipe_read_call(IoWork *w) {
  w->data = NULL;
  w->code = pipe_transfer((char *)&w->word, sizeof(w->word), false);
  if (w->code || !w->word) return;
  // Only the three benchmark sizes are legal. Check before allocating.
  if (w->word != 64 && w->word != 65536 && w->word != 16777216) {
    w->code = EINVAL;
    return;
  }
  w->data = malloc(w->word);
  w->code = w->data ? pipe_transfer(w->data, w->word, false) : ENOMEM;
}

static Term pipe_read_pack(Env e, IoWork *w) {
  if (w->code) {
    free(w->data);
    return io_fail(e, w->code, NULL);
  }
  if (!w->word) return io_done(e, term_pak(CID(None), 0));
  Term zero = 0;
  Term buf = blk_new(e, false, __builtin_ctz(w->word) - 2, 0, 1, &zero);
  if (!err_seen(e.mem)) {
    memcpy(blk_ptr(e.mem, blk_loc(e.mem, buf), 0), w->data, w->word);
  }
  free(w->data);
  return io_done(e, io_box(e, CID(Some), buf));
}

static Term pipe_read_run(Env e, Term *f, IoWork *w) {
  return io_work(w, pipe_read_call, pipe_read_pack);
}

static void pipe_write_call(IoWork *w) {
  w->code = pipe_transfer((char *)&w->word, sizeof(w->word), true);
  if (!w->code) w->code = pipe_transfer(w->data, w->word, true);
}

static Term pipe_write_pack(Env e, IoWork *w) {
  free(w->data);
  return io_res(e, w, term_pak(CID(Unit), 0));
}

static Term pipe_write_run(Env e, Term *f, IoWork *w) {
  Term buf = f[0];
  w->word = 4u << blk_cls(buf);
  w->data = malloc(w->word);
  if (!w->data) {
    blk_free(e, buf);
    return io_fail(e, ENOMEM, NULL);
  }
  memcpy(w->data, blk_ptr(e.mem, blk_loc(e.mem, buf), 0), w->word);
  blk_free(e, buf);
  return io_work(w, pipe_write_call, pipe_write_pack);
}

static void __attribute__((constructor)) pipe_use(void) {
  io_eff(CID(Pipe.read), pipe_read_run);
  io_eff(CID(Pipe.write), pipe_write_run);
}
