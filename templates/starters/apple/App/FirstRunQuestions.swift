#if MODULE_FIRST_RUN
// The questions `product.json` declares under `first_run`, in order. The workshop writes this file.
// To change a question, edit `product.json` and run the factory's `make update`.
extension FirstRunQuestion {
    // A title or help line from product.json can be long, so the formatter leaves this list alone.
    // swift-format-ignore
    static let all: [FirstRunQuestion] = [
{{FIRST_RUN_QUESTIONS}}
    ]
}
#endif
