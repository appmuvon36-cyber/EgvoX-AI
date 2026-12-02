"""Onboarding option sets for the egocentric-video, data-annotation, QA, AI and robotics workforce (values only; the web
and native clients hold the English/Indonesian labels in lib/onboarding-options.ts, kept in sync by a test).

Sources for the option sets: capture practice of public egocentric datasets (head-, chest- and glasses-mounted RGB with IMU
and gaze, e.g. Ego4D / Ego-Exo4D / Aria), robot-learning datasets (manipulation trajectories, hand pose, depth) and the
annotation types and tools used by data-labeling vendors.
"""
from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

DEVICE_TYPES = ("smartphone", "action_camera", "smart_glasses", "camera_360", "body_camera", "head_mounted_rig",
                "mirrorless_dslr", "depth_camera", "stereo_camera", "vr_ar_headset", "data_glove", "other")
MOUNTS = ("head_strap", "helmet", "glasses", "chest_harness", "shoulder", "wrist", "handheld", "gimbal", "tripod", "vehicle_mount")
RESOLUTIONS = ("720p", "1080p", "1440p", "4k", "5k_plus")
FRAME_RATES = ("24", "30", "60", "120", "240")
CAPTURE_FEATURES = ("stabilization", "wide_fov", "audio", "imu", "gps", "depth", "eye_gaze", "hand_tracking", "low_light",
                    "hdr", "time_sync", "raw_log")
ENVIRONMENTS = ("home", "kitchen", "office", "workshop", "factory", "warehouse", "retail_store", "restaurant", "farm",
                "construction_site", "laboratory", "outdoor_urban", "outdoor_nature", "vehicle", "gym_sports")
ANNOTATION_TYPES = ("bounding_box", "polygon", "semantic_segmentation", "instance_segmentation", "keypoints_pose", "hand_pose",
                    "hand_object_interaction", "action_segmentation", "activity_classification", "object_tracking",
                    "video_captioning", "narration_dense_description", "cuboid_3d", "point_cloud_lidar", "depth_annotation",
                    "gaze_annotation", "audio_transcription", "robot_trajectory_labeling", "task_success_labeling",
                    "llm_preference_rlhf", "text_classification")
ANNOTATION_TOOLS = ("cvat", "label_studio", "labelbox", "v7_darwin", "supervisely", "superannotate", "encord", "roboflow",
                    "basic_ai", "segments_ai", "kili", "scale_studio", "vgg_via", "elan", "custom_internal", "other")
QA_TYPES = ("annotation_review", "capture_review", "consensus_adjudication", "gold_set_creation", "guideline_writing",
            "rights_consent_review", "technical_validation", "metrics_reporting")
LANGUAGES = ("id", "en", "ms", "jv", "su", "zh", "ja", "ko", "th", "vi", "tl", "hi", "ar", "es", "pt", "fr", "de", "ru", "tr", "bn")
PHONE_PLATFORMS = ("ios", "android")


def _subset(values: list[str], allowed: tuple[str, ...], field: str) -> list[str]:
    bad = sorted(set(values) - set(allowed))
    if bad:
        raise ValueError(f"Unknown {field}: {', '.join(bad[:5])}")
    return sorted(set(values), key=values.index)


class CaptureCapabilities(BaseModel):
    model_config = ConfigDict(extra="forbid")
    device_types: list[str] = Field(default_factory=list, max_length=len(DEVICE_TYPES))
    device_models: list[str] = Field(default_factory=list, max_length=6)
    phone_platform: Literal[PHONE_PLATFORMS] | None = None  # type: ignore[valid-type]
    mounts: list[str] = Field(default_factory=list, max_length=len(MOUNTS))
    max_resolution: Literal[RESOLUTIONS] | None = None  # type: ignore[valid-type]
    max_frame_rate: Literal[FRAME_RATES] | None = None  # type: ignore[valid-type]
    features: list[str] = Field(default_factory=list, max_length=len(CAPTURE_FEATURES))
    environments: list[str] = Field(default_factory=list, max_length=len(ENVIRONMENTS))

    @field_validator("device_types")
    @classmethod
    def _dt(cls, v): return _subset(v, DEVICE_TYPES, "device type")

    @field_validator("mounts")
    @classmethod
    def _m(cls, v): return _subset(v, MOUNTS, "mount")

    @field_validator("features")
    @classmethod
    def _f(cls, v): return _subset(v, CAPTURE_FEATURES, "capture feature")

    @field_validator("environments")
    @classmethod
    def _e(cls, v): return _subset(v, ENVIRONMENTS, "environment")

    @field_validator("device_models")
    @classmethod
    def _models(cls, v):
        out = [m.strip() for m in v if m and m.strip()]
        if any(len(m) > 80 for m in out):
            raise ValueError("Device model names are limited to 80 characters")
        return out


class AnnotationCapabilities(BaseModel):
    model_config = ConfigDict(extra="forbid")
    annotation_types: list[str] = Field(default_factory=list, max_length=len(ANNOTATION_TYPES))
    tools: list[str] = Field(default_factory=list, max_length=len(ANNOTATION_TOOLS))
    experience_years: int | None = Field(default=None, ge=0, le=40)

    @field_validator("annotation_types")
    @classmethod
    def _t(cls, v): return _subset(v, ANNOTATION_TYPES, "annotation type")

    @field_validator("tools")
    @classmethod
    def _tools(cls, v): return _subset(v, ANNOTATION_TOOLS, "annotation tool")


class QaCapabilities(BaseModel):
    model_config = ConfigDict(extra="forbid")
    review_types: list[str] = Field(default_factory=list, max_length=len(QA_TYPES))
    experience_years: int | None = Field(default=None, ge=0, le=40)

    @field_validator("review_types")
    @classmethod
    def _r(cls, v): return _subset(v, QA_TYPES, "QA review type")


class FreelancerCapabilities(BaseModel):
    model_config = ConfigDict(extra="forbid")
    activity_slugs: list[str] = Field(default_factory=list, max_length=80)
    capture: CaptureCapabilities = Field(default_factory=CaptureCapabilities)
    annotation: AnnotationCapabilities = Field(default_factory=AnnotationCapabilities)
    qa: QaCapabilities = Field(default_factory=QaCapabilities)
    languages: list[str] = Field(default_factory=list, max_length=20)
    weekly_hours: int | None = Field(default=None, ge=1, le=80)

    @field_validator("languages")
    @classmethod
    def _l(cls, v): return _subset(v, LANGUAGES, "language")

    @field_validator("activity_slugs")
    @classmethod
    def _a(cls, v):
        import re
        if any(not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", s) for s in v):
            raise ValueError("Invalid activity category")
        return sorted(set(v), key=v.index)


# Enterprise intake ---------------------------------------------------------------------------------------------------
USE_CASES = ("robot_learning_manipulation", "humanoid_embodied_ai", "autonomous_mobile_robots", "action_recognition",
             "ar_vr_assistants", "smart_glasses_ai", "industrial_process_analytics", "workplace_safety",
             "retail_analytics", "foundation_model_pretraining", "evaluation_benchmark", "other")
MODALITIES = ("rgb_egocentric", "rgb_exocentric", "stereo", "depth", "imu", "audio", "eye_gaze", "hand_pose", "body_pose",
              "point_cloud", "robot_proprioception", "gripper_state", "narration_text")
DELIVERY_FORMATS = ("mp4_jsonl", "mp4_coco", "rosbag", "lerobot_hf", "rlds_tfds", "webdataset", "hdf5", "custom")


class InquirySpecification(BaseModel):
    model_config = ConfigDict(extra="forbid")
    activity_slugs: list[str] = Field(default_factory=list, max_length=40)
    use_cases: list[str] = Field(default_factory=list, max_length=len(USE_CASES))
    modalities: list[str] = Field(default_factory=list, max_length=len(MODALITIES))
    annotation_types: list[str] = Field(default_factory=list, max_length=len(ANNOTATION_TYPES))
    device_types: list[str] = Field(default_factory=list, max_length=len(DEVICE_TYPES))
    delivery_formats: list[str] = Field(default_factory=list, max_length=len(DELIVERY_FORMATS))
    target_countries: list[str] = Field(default_factory=list, max_length=30)

    @field_validator("use_cases")
    @classmethod
    def _u(cls, v): return _subset(v, USE_CASES, "use case")

    @field_validator("modalities")
    @classmethod
    def _mo(cls, v): return _subset(v, MODALITIES, "modality")

    @field_validator("annotation_types")
    @classmethod
    def _at(cls, v): return _subset(v, ANNOTATION_TYPES, "annotation type")

    @field_validator("device_types")
    @classmethod
    def _dv(cls, v): return _subset(v, DEVICE_TYPES, "device type")

    @field_validator("delivery_formats")
    @classmethod
    def _df(cls, v): return _subset(v, DELIVERY_FORMATS, "delivery format")

    @field_validator("target_countries")
    @classmethod
    def _tc(cls, v):
        from shared.countries import normalize_country
        return sorted({normalize_country(c) for c in v})

    @field_validator("activity_slugs")
    @classmethod
    def _as(cls, v):
        import re
        if any(not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", s) for s in v):
            raise ValueError("Invalid activity category")
        return sorted(set(v), key=v.index)
