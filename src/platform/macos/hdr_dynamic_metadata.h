/**
 * @file src/platform/macos/hdr_dynamic_metadata.h
 * @brief Pure C++ dynamic HDR metadata generation, temporal stabilization, and HEVC Annex-B splicing.
 *
 * Zero Objective-C / Metal / FFmpeg dependencies so the entire bitstream writer,
 * CRC-32/MPEG-2 trailer, scene-change detector, EMA filters, 64-slot frame-index
 * staging queue, and Annex-B NALU splicer are 100% unit-testable.
 */
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <vector>

namespace video::macos_hdr {

  // ============================================================================
  // Constants & Wire-Stable Enum
  // ============================================================================

  /// Wire-stable dynamic HDR format values matching RTSP `X-SS-Dynamic-HDR`.
  enum class dynamic_hdr_format_e : std::uint8_t {
    none = 0,
    hdr10_plus = 1,
    hdr_vivid_pq = 2,
    hdr_vivid_hlg = 3,
    dolby_vision_8_1 = 4,
    dolby_vision_8_4 = 5,
  };

  inline constexpr std::size_t kHdr10PlusPercentiles = 9;
  inline constexpr std::array<std::uint8_t, kHdr10PlusPercentiles> kHdr10PlusPercentages {
    1, 5, 10, 25, 50, 75, 90, 95, 99
  };

  inline constexpr int kHdr10PlusNormalizedScale = 100000;
  inline constexpr std::uint8_t kHdr10PlusAppVersion = 1;
  inline constexpr float kHdr10PlusPqReferenceNits = 10000.0f;

  // ST 2094-40 8.5.4 reserved slots in Application Version 1:
  // idx 1 (5%) = V1 = 0 (sentinel telling consumers like libplacebo to fall back to maxSCL),
  // idx 2 (10%) = V2 = 255 (0.00255 * 100000).
  inline constexpr std::size_t kHdr10PlusReservedV1Index = 1;
  inline constexpr std::size_t kHdr10PlusReservedV2Index = 2;
  inline constexpr int kHdr10PlusReservedV1 = 0;
  inline constexpr int kHdr10PlusReservedV2 = 255;

  inline constexpr std::array<std::uint8_t, 6> kHdr10PlusT35Prefix {
    0xB5,  // itu_t_t35_country_code: United States
    0x00, 0x3C,  // terminal_provider_code: SMPTE
    0x00, 0x01,  // terminal_provider_oriented_code: HDR10+
    0x04,  // application_identifier: SMPTE ST 2094-40
  };

  // Dolby Vision CM v2.9 Level 1 clamp bounds (dovi_tool ExtMetadataBlockLevel1)
  inline constexpr std::uint16_t kDvL1MinPqMax = 12;
  inline constexpr std::uint16_t kDvL1MaxPqMin = 2081;
  inline constexpr std::uint16_t kDvL1MaxPqMax = 4095;
  inline constexpr std::uint16_t kDvL1AvgPqMin = 819;

  // Upper bound for a single generated HEVC UNSPEC62 NAL (2B header + EPB-escaped RPU).
  inline constexpr std::size_t kMaxDvRpuNalSize = 256;

  // Upper bound for a single generated HEVC Prefix SEI Annex-B NAL (HDR10+ T.35).
  inline constexpr std::size_t kMaxHdr10PlusSeiSize = 256;

  // ============================================================================
  // Frame Luminance Statistics & PQ Math
  // ============================================================================

  struct frame_luminance_stats_t {
    float min_maxrgb = 0.0f;  ///< Minimum frame maxRGB luminance (nits)
    float max_maxrgb = 0.0f;  ///< Maximum frame maxRGB luminance (nits)
    float avg_maxrgb = 0.0f;  ///< Linear-light mean maxRGB (nits)
    float avg_maxrgb_pq = 0.0f;  ///< PQ-domain mean maxRGB in [0, 1] (NOT PQ(mean(nits)))
    float percentile_1_pq = 0.0f;  ///< 1st percentile in PQ domain [0, 1]
    float percentile_10_pq = 0.0f;  ///< 10th percentile in PQ domain [0, 1]
    float percentile_90_pq = 0.0f;  ///< 90th percentile in PQ domain [0, 1]
    float percentile_99 = 0.0f;  ///< 99th percentile maxRGB (nits)
    float near_black_fraction = 0.0f;  ///< Fraction of pixels in PQ bin 0 [0, 1]
    bool near_black_stats_valid = false;
    std::array<float, kHdr10PlusPercentiles> distribution_maxrgb {};  ///< nits at kHdr10PlusPercentages
    std::uint64_t sample_sequence = 0;  ///< Monotonic analyzer sample counter
    bool valid = false;
  };

  /// SMPTE ST 2084 OETF: linear luminance in nits [0, 10000] -> normalized PQ [0, 1].
  float nits_to_pq(float nits);

  /// SMPTE ST 2084 EOTF: normalized PQ [0, 1] -> linear luminance in nits [0, 10000].
  float pq_to_nits(float pq);

  /// Normalized PQ [0, 1] -> rounded 12-bit PQ code [0, 4095].
  std::uint16_t pq_to_u12_rounded(float pq);

  /// Linear luminance in nits -> rounded 12-bit PQ code (1000 nits -> 3079, 4000 -> 3696, 0.0001 -> 7).
  std::uint16_t nits_to_pq_u12_rounded(float nits);

  /// Resolve HDR10+ target display maximum luminance (nits) clamped to [1, 10000].
  /// Uses client maxBrightness when provided (>0), else mastering peak, else 1000.
  std::uint16_t resolve_target_display_luminance(
    std::optional<std::uint16_t> client_max_nits,
    std::uint16_t mastering_peak_nits
  );

  /// Derive complete frame_luminance_stats_t from a 256-bin uniform PQ histogram + scalar reductions.
  frame_luminance_stats_t stats_from_pq_histogram(
    const std::array<std::uint32_t, 256> &histogram,
    std::uint32_t sample_count,
    float min_nits,
    float max_nits,
    float avg_nits,
    float avg_pq,
    std::uint64_t sample_sequence
  );

  // ============================================================================
  // Static HDR10 In-Band HEVC Prefix SEI (ST.2086 MDCV 137 + CLLI 144)
  // ============================================================================

  /// Append a single HEVC prefix SEI NAL unit (`00 00 00 01 4E 01` + EPB-escaped RBSP with 0x80).
  void append_hevc_prefix_sei(
    std::uint32_t payload_type,
    std::span<const std::uint8_t> payload,
    std::vector<std::uint8_t> &out
  );

  /// Build an Annex-B HEVC prefix SEI NAL (payloadType = 137) wrapping a 24-byte ST.2086 MDCV payload.
  std::vector<std::uint8_t> build_hevc_mdcv_sei(const std::array<std::uint8_t, 24> &mdcv_payload);

  /// Build an Annex-B HEVC prefix SEI NAL (payloadType = 144) wrapping a 4-byte CLLI payload.
  std::vector<std::uint8_t> build_hevc_clli_sei(const std::array<std::uint8_t, 4> &clli_payload);

  // ============================================================================
  // HDR10+ (SMPTE ST 2094-40 Application Version 1)
  // ============================================================================

  struct hdr10plus_frame_metadata_t {
    int maxscl = 0;
    int average_maxrgb = 0;
    std::array<int, kHdr10PlusPercentiles> distribution_maxrgb {};
    std::uint16_t targeted_system_display_maximum_luminance = 1000;
    bool tone_mapping = false;
    std::uint16_t knee_point_x = 0;
    std::uint16_t knee_point_y = 0;
    std::array<std::uint16_t, 15> bezier_curve_anchors {};
    std::uint8_t bezier_curve_anchor_count = 0;
    bool saturation_mapping = false;
    std::uint8_t saturation_weight = 8;
    bool valid = false;
  };

  /// Derive normalized ST 2094-40 Application Version 1 metadata fields from frame luminance stats.
  hdr10plus_frame_metadata_t hdr10plus_from_luminance(
    float peak_maxrgb,
    float average_maxrgb,
    std::uint16_t target_display_luminance,
    const float *distribution = nullptr
  );

  /// Serialize a complete ITU-T T.35 payload (`B5 00 3C 00 01 04` + ST 2094-40 v1 body) into @p out_t35.
  bool serialize_hdr10plus_t35(
    const frame_luminance_stats_t &stats,
    std::uint16_t target_display_luminance,
    std::vector<std::uint8_t> &out_t35
  );

  /// Serialize a complete Annex-B HEVC Prefix SEI (`00 00 00 01 4E 01`, pt=4, T.35, EPB, 0x80).
  bool build_hdr10plus_hevc_sei(
    const frame_luminance_stats_t &stats,
    std::uint16_t target_display_luminance,
    std::vector<std::uint8_t> &out_sei_annexb
  );

  // ============================================================================
  // Dolby Vision Profile 8.1 & 8.4 (HEVC UNSPEC62 RPU)
  // ============================================================================

  struct dv_frame_metadata_t {
    std::uint16_t min_pq = 0;
    std::uint16_t max_pq = 0;
    std::uint16_t avg_pq = 0;
    bool scene_refresh = false;
  };

  struct dv_session_config_t {
    std::uint16_t source_mastering_peak_nits = 1000;
    std::uint16_t mastering_min_nits_x10000 = 1;
    std::uint16_t max_cll_nits = 0;
    std::uint16_t max_fall_nits = 0;
    std::uint16_t active_area_left = 0;
    std::uint16_t active_area_right = 0;
    std::uint16_t active_area_top = 0;
    std::uint16_t active_area_bottom = 0;
  };

  /// MPEG-2 CRC-32 (poly 0x04C11DB7, init 0xFFFFFFFF, no reflection, no final XOR).
  std::uint32_t crc32_mpeg2(const std::uint8_t *data, std::size_t size);

  /// Clamp Dolby Vision L1 values into CM v2.9 domain.
  dv_frame_metadata_t clamp_dv_level1(std::uint16_t min_pq, std::uint16_t max_pq, std::uint16_t avg_pq);

  /// Derive raw (unsmoothed) Dolby Vision L1 metadata from analyzer stats.
  std::optional<dv_frame_metadata_t> dv_frame_metadata_from_stats(const frame_luminance_stats_t &stats);

  class dv_rpu_generator_t {
  public:
    /// Prebuild both templates (scene_refresh_flag = ue(0) and ue(1)).
    bool configure(const dv_session_config_t &config);

    bool configured() const {
      return configured_;
    }

    /// Generate complete UNSPEC62 NAL (`0x7C 0x01` + EPB-escaped RPU, no start code).
    /// Returned span stays valid until the next generate() or reset().
    std::span<const std::uint8_t> generate(const dv_frame_metadata_t &metadata);

    void reset();

  private:
    struct template_t {
      std::array<std::uint8_t, kMaxDvRpuNalSize> bytes {};
      std::uint16_t size = 0;
      std::uint32_t l1_bit_offset = 0;

      bool empty() const {
        return size == 0;
      }
    };

    static bool build_template(const dv_session_config_t &config, bool scene_refresh, template_t &out);

    template_t plain_ {};
    template_t refresh_ {};
    std::array<std::uint8_t, kMaxDvRpuNalSize> scratch_ {};
    std::array<std::uint8_t, kMaxDvRpuNalSize> nal_ {};
    bool configured_ = false;
  };

  // ============================================================================
  // Scene-Change Detection & Temporal EMA Smoothing
  // ============================================================================

  class scene_change_detector_t {
  public:
    bool observe(const frame_luminance_stats_t &stats);
    void reset();

  private:
    static bool differs_materially(
      const frame_luminance_stats_t &previous,
      const frame_luminance_stats_t &current
    );

    frame_luminance_stats_t previous_ {};
    std::uint64_t last_sample_sequence_ = 0;
    bool initialized_ = false;
  };

  class hdr_luminance_ema_t {
  public:
    static constexpr float kAlpha = 0.15f;

    void update(const frame_luminance_stats_t &raw, bool snap_reset = false);
    frame_luminance_stats_t smoothed(const frame_luminance_stats_t &raw) const;
    void reset();

    bool initialized() const {
      return initialized_;
    }

  private:
    float min_maxrgb_ = 0.0f;
    float max_maxrgb_ = 0.0f;
    float avg_maxrgb_ = 0.0f;
    float percentile_99_ = 0.0f;
    std::array<float, kHdr10PlusPercentiles> distribution_maxrgb_ {};
    bool initialized_ = false;
  };

  class dv_level1_temporal_filter_t {
  public:
    static constexpr float kAlpha = 0.15f;

    dv_frame_metadata_t update(const dv_frame_metadata_t &raw);
    void reset();

  private:
    float min_pq_ = 0.0f;
    float max_pq_ = 0.0f;
    float avg_pq_ = 0.0f;
    bool initialized_ = false;
  };

  // ============================================================================
  // Per-Frame Inline Dynamic HDR Payload & Unified Per-Session Controller
  // ============================================================================

  /**
   * @brief Fixed-capacity per-frame dynamic HDR payload carried directly on the encoder's
   *        per-frame context (`frame_ctx_t`), eliminating cross-thread staging queues,
   *        mutex contention, and per-frame heap allocations.
   */
  struct dynamic_hdr_frame_payload_t {
    dynamic_hdr_format_e format = dynamic_hdr_format_e::none;
    std::uint16_t size = 0;
    std::array<std::uint8_t, kMaxDvRpuNalSize> bytes {};

    bool empty() const {
      return format == dynamic_hdr_format_e::none || size == 0;
    }

    const std::uint8_t *data() const {
      return bytes.data();
    }
  };

  struct dynamic_hdr_session_config_t {
    dynamic_hdr_format_e format = dynamic_hdr_format_e::none;
    std::uint16_t target_display_luminance_nits = 1000;
    dv_session_config_t dv_config {};
  };

  class dynamic_hdr_session_t {
  public:
    bool configure(const dynamic_hdr_session_config_t &config);
    void disable();

    bool enabled() const {
      return enabled_;
    }

    dynamic_hdr_format_e format() const {
      return format_;
    }

    /// Generate the per-frame HDR10+ prefix SEI or Dolby Vision UNSPEC62 RPU payload
    /// on the encoder submission thread to attach directly to `frame_ctx_t`.
    dynamic_hdr_frame_payload_t generate(const frame_luminance_stats_t &stats);

  private:
    dynamic_hdr_format_e format_ = dynamic_hdr_format_e::none;
    std::uint16_t target_display_nits_ = 1000;
    bool enabled_ = false;

    scene_change_detector_t scene_detector_ {};
    hdr_luminance_ema_t hdr10plus_ema_ {};
    dv_level1_temporal_filter_t dv_filter_ {};
    dv_rpu_generator_t dv_generator_ {};
    std::optional<dv_frame_metadata_t> last_dv_metadata_;
    std::optional<frame_luminance_stats_t> last_hdr10plus_stats_;
    bool pending_scene_refresh_ = false;
  };

}  // namespace video::macos_hdr
