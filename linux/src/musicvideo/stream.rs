//! Which of YouTube's codecs this machine decodes. Choosing and resolving the stream itself is shared with the server.

pub use flaccy_library::music_video::stream::*;

fn caps(codec: Codec) -> &'static str {
    match codec {
        Codec::Av1 => "video/x-av1",
        Codec::Vp9 => "video/x-vp9",
        Codec::H264 => "video/x-h264",
    }
}

/// A codec this machine can decode, and whether a GPU does the work.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Decodable {
    pub codec: Codec,
    pub hardware: bool,
}

/// Asks the GStreamer registry which of YouTube's codecs playbin would find a
/// decoder for, and which of those decoders are hardware. Only decoders
/// ranked high enough for playbin to plug them count.
pub fn decodable_codecs() -> Vec<Decodable> {
    let factories = gst::ElementFactory::factories_with_type(
        gst::ElementFactoryType::DECODER | gst::ElementFactoryType::MEDIA_VIDEO,
        gst::Rank::MARGINAL,
    );
    Codec::ALL
        .into_iter()
        .filter_map(|codec| {
            let caps = gst::Caps::builder(caps(codec)).build();
            let decoders: Vec<&gst::ElementFactory> = factories
                .iter()
                .filter(|factory| factory.can_sink_any_caps(&caps))
                .collect();
            if decoders.is_empty() {
                return None;
            }
            let hardware = decoders.iter().any(|factory| {
                factory
                    .metadata(gst::ELEMENT_METADATA_KLASS)
                    .is_some_and(|klass| klass.contains("Hardware"))
            });
            Some(Decodable { codec, hardware })
        })
        .collect()
}

/// Orders the decodable codecs by what they cost here. A GPU decodes any of
/// them for free, so there the smallest stream wins: AV1 carries the same
/// picture in about a third of H.264's bytes. In software H.264 is by far the
/// cheapest to decode, AV1 the dearest.
pub fn preference(decodable: &[Decodable]) -> Vec<Codec> {
    let rank = |entry: &Decodable| -> usize {
        match (entry.hardware, entry.codec) {
            (true, Codec::Av1) => 0,
            (true, Codec::Vp9) => 1,
            (true, Codec::H264) => 2,
            (false, Codec::H264) => 3,
            (false, Codec::Vp9) => 4,
            (false, Codec::Av1) => 5,
        }
    };
    let mut ordered = decodable.to_vec();
    ordered.sort_by_key(rank);
    ordered.into_iter().map(|entry| entry.codec).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_gpu_decoder_puts_the_smallest_stream_first() {
        let nvidia = [
            Decodable {
                codec: Codec::H264,
                hardware: true,
            },
            Decodable {
                codec: Codec::Vp9,
                hardware: false,
            },
            Decodable {
                codec: Codec::Av1,
                hardware: true,
            },
        ];
        assert_eq!(
            preference(&nvidia),
            vec![Codec::Av1, Codec::H264, Codec::Vp9]
        );
        let software = [
            Decodable {
                codec: Codec::Av1,
                hardware: false,
            },
            Decodable {
                codec: Codec::Vp9,
                hardware: false,
            },
            Decodable {
                codec: Codec::H264,
                hardware: false,
            },
        ];
        assert_eq!(
            preference(&software),
            vec![Codec::H264, Codec::Vp9, Codec::Av1]
        );
    }
}
