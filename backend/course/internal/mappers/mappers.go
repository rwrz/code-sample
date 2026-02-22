package mappers

import (
	"github.com/yodsoft/code-sample/backend/course"
	"github.com/yodsoft/code-sample/backend/course/db/models"
)

// goverter:converter
// goverter:matchIgnoreCase
// goverter:useZeroValueOnPointerInconsistency
type LessonMapper interface {
	// goverter:ignore state sizeCache unknownFields
	DbLessonToModel(lesson *models.Lesson) *course.Lesson
	DbLessonSliceToModel(lessons models.LessonSlice) []*course.Lesson
}
