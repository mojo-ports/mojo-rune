# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-log/src/record.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Metadata and Record with their builders.

Rust borrows `&'a str` fields; the port owns Strings. The `&'static` distinction is kept as a
flag so `module_path_static()` and `file_static()` answer as upstream does.
"""

from rune_log.level import Level


@fieldwise_init
struct Metadata(Copyable, Movable):
    var level: Level
    var target: String

    @staticmethod
    def builder() -> MetadataBuilder:
        return MetadataBuilder()


struct MetadataBuilder(Copyable, Movable):
    var metadata: Metadata

    def __init__(out self):
        self.metadata = Metadata(Level.Info, String(""))

    def level(var self, arg: Level) -> Self:
        self.metadata.level = arg
        return self^

    def target(var self, target: String) -> Self:
        self.metadata.target = target
        return self^

    def build(self) -> Metadata:
        return self.metadata.copy()


struct Record(Copyable, Movable):
    var metadata: Metadata
    var args: String
    var module_path: Optional[String]
    var module_path_is_static: Bool
    var file: Optional[String]
    var file_is_static: Bool
    var line: Optional[Int]

    def __init__(out self, var metadata: Metadata, var args: String,
                 module_path: Optional[String], module_path_is_static: Bool,
                 file: Optional[String], file_is_static: Bool, line: Optional[Int]):
        self.metadata = metadata^
        self.args = args^
        self.module_path = module_path
        self.module_path_is_static = module_path_is_static
        self.file = file
        self.file_is_static = file_is_static
        self.line = line

    @staticmethod
    def builder() -> RecordBuilder:
        return RecordBuilder()

    def level(self) -> Level:
        return self.metadata.level

    def target(self) -> String:
        return self.metadata.target.copy()

    def metadata_copy(self) -> Metadata:
        return self.metadata.copy()

    def module_path_value(self) -> Optional[String]:
        return self.module_path.copy()

    def module_path_static(self) -> Optional[String]:
        if self.module_path_is_static:
            return self.module_path.copy()
        return None

    def file_value(self) -> Optional[String]:
        return self.file.copy()

    def file_static(self) -> Optional[String]:
        if self.file_is_static:
            return self.file.copy()
        return None


struct RecordBuilder(Copyable, Movable):
    var record: Record

    def __init__(out self):
        self.record = Record(
            Metadata.builder().build(), String(""), None, False, None, False, None
        )

    def args(var self, args: String) -> Self:
        self.record.args = args
        return self^

    def metadata(var self, metadata: Metadata) -> Self:
        self.record.metadata = metadata.copy()
        return self^

    def level(var self, level: Level) -> Self:
        self.record.metadata.level = level
        return self^

    def target(var self, target: String) -> Self:
        self.record.metadata.target = target
        return self^

    def module_path(var self, path: Optional[String]) -> Self:
        self.record.module_path = path.copy()
        self.record.module_path_is_static = False
        return self^

    def module_path_static(var self, path: Optional[String]) -> Self:
        self.record.module_path = path.copy()
        self.record.module_path_is_static = True
        return self^

    def file(var self, file: Optional[String]) -> Self:
        self.record.file = file.copy()
        self.record.file_is_static = False
        return self^

    def file_static(var self, file: Optional[String]) -> Self:
        self.record.file = file.copy()
        self.record.file_is_static = True
        return self^

    def line(var self, line: Optional[Int]) -> Self:
        self.record.line = line
        return self^

    def build(self) -> Record:
        return self.record.copy()
