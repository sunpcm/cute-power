// No trial text, character codes or DOM nodes enter the playback engine.
// A composition is committed by compositionend alone. Input events may be
// delivered on either side of it, even well outside the rhythm merge window.
export class TrialInput {
  private composing = false;

  begin() { this.composing = true; }

  finish(hasCommit: boolean) {
    const accepted = this.composing && hasCommit;
    this.composing = false;
    return accepted;
  }

  input(type: string, isComposing: boolean) {
    if (this.composing || isComposing) return;
    if (type === "deleteContentBackward") return "gentle";
    if (type === "insertText" || type === "insertLineBreak") return "text";
  }
}
