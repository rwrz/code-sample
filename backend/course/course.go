package course

import (
	"context"

	"github.com/yodsoft/code-sample/backend/common/metadata"
)

// Course component for managing course lessons.
type Course interface {
	// GetLesson retrieves a lesson by ID
	GetLesson(ctx context.Context, meta metadata.RequestMetadata, req *GetLessonRequest) (*GetLessonResponse, error)

	// UpsertLesson creates or updates a lesson
	UpsertLesson(ctx context.Context, meta metadata.RequestMetadata, req *UpsertLessonRequest) (*UpsertLessonResponse, error)
}
