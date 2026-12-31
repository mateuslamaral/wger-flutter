# Switch PR pictures, for Mateus's approval before the TestFlight build

Not code: a pictures-only branch, never merged. Made from the switch PR's head `5efe6583` (`freya-link/switch-on`, after its code review).

- `watch/watch_board.png`: the seven Watch screens, Apple Watch Series 12 (42 mm) simulator, Portuguese, all at one
  size: led start waiting; after 30 s (Só no relógio, shortened in the code review); Hoje with a phone workout (Acompanhar); a followed set;
  after Encerrar on the Watch; after the iPhone ended it ("Sem salvar", with sets); Health save failed. After either
  end the Watch asks nothing: the summary shows the counts and "Salvando no Saúde…", and leaves once Health has
  saved. Only a failed save asks.
- `watch/watch_<screen>.png`: each screen alone.
- `phone/phone_board_1x.png` and `phone/phone_<state>_<size>_<page>.png`: gym mode's top bar, real fonts and icons, no
  Debug ribbon, set and rest page: `following` (crimson watch: "Relógio acompanhando") and `watch_alone` (struck-through
  watch: "Treino em andamento no relógio", the Watch runs its own workout), at 1x/393 pt and 3x/320 pt. After an end
  on either device the phone closes gym mode with no question.
