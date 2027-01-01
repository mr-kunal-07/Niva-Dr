// The browser resamples the input to the AudioContext's 16 kHz clock.
class VisitCapture extends AudioWorkletProcessor {
  constructor() {
    super();
    this.frame = new Float32Array(1600);
    this.offset = 0;
    this.ended = false;
    this.port.onmessage = () => {
      this.ended = true;
      if (this.offset) this.port.postMessage(this.frame.slice(0, this.offset));
      this.port.postMessage(null);
    };
  }
  process(inputs) {
    if (this.ended) return false;
    const mono = inputs[0][0];
    if (mono) {
      for (const sample of mono) {
        this.frame[this.offset++] = sample;
        if (this.offset === this.frame.length) {
          this.port.postMessage(this.frame);
          this.offset = 0;
        }
      }
    }
    return true;
  }
}
registerProcessor("niva-visit", VisitCapture);
