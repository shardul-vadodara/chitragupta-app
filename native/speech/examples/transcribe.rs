//! Try it: cargo run --release --example transcribe -- model.tzf silero_vad.onnx gu recording.m4a ...

fn main() {
    let a: Vec<String> = std::env::args().skip(1).collect();
    for f in &a[3..] {
        let t = std::time::Instant::now();
        let said = speech::transcribe(a[0].as_ref(), a[1].as_ref(), f.as_ref(), &a[2], 4);
        println!("{f}\t{:.2}s\t{said:?}", t.elapsed().as_secs_f32());
    }
}
