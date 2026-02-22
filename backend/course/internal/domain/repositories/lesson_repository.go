package repositories

import (
	"context"
	"fmt"

	"github.com/yodsoft/code-sample/backend/course/db/models"
)

// GetByIdParams contains parameters for getting a lesson by ID
type GetByIdParams struct {
	LessonID string
}

func (p GetByIdParams) GetCacheKey() string {
	return fmt.Sprintf("ILessonRepository:GetById:%s", p.LessonID)
}

func (p GetByIdParams) GetLoggerParams() []any {
	return []any{
		"method", "GetById",
		"lesson_id", p.LessonID,
	}
}

// Cache tag for lesson-based invalidation
func LessonTag(lessonID string) string {
	return fmt.Sprintf("ILessonRepository:lesson_id:%s", lessonID)
}

// ILessonRepository defines the interface for lesson data operations
type ILessonRepository interface {
	// GetById returns a lesson by ID
	GetById(ctx context.Context, params *GetByIdParams) (*models.Lesson, error)
	// Upsert creates or updates a lesson
	Upsert(ctx context.Context, lesson *models.Lesson) error
}
