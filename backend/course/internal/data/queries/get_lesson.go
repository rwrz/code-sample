package queries

import (
	"context"
	"database/sql"
	"fmt"
	"log/slog"

	"github.com/samber/do"

	"github.com/yodsoft/code-sample/backend/common/interfaces"
	"github.com/yodsoft/code-sample/backend/common/metadata"
	"github.com/yodsoft/code-sample/backend/course"
	domainQueries "github.com/yodsoft/code-sample/backend/course/internal/domain/queries"
	"github.com/yodsoft/code-sample/backend/course/internal/domain/repositories"
	"github.com/yodsoft/code-sample/backend/course/internal/mappers/generated"
)

// Constructor for the executor
func NewGetLessonQueryExecutor(di *do.Injector) domainQueries.IGetLessonQueryExecutor {
	return interfaces.NewUCExecutor(do.MustInvoke[domainQueries.IGetLessonQuery](di))
}

// Constructor for the query
func NewGetLessonQuery(di *do.Injector) (domainQueries.IGetLessonQuery, error) {
	return &GetLessonQueryImpl{
		logger:           do.MustInvoke[*slog.Logger](di).With("use_case", "IGetLessonQuery"),
		lessonRepository: do.MustInvoke[repositories.ILessonRepository](di),
		mapper:           &generated.LessonMapperImpl{},
	}, nil
}

// Implementation of the query
type GetLessonQueryImpl struct {
	interfaces.BaseUseCase[*course.GetLessonRequest]
	logger           *slog.Logger
	lessonRepository repositories.ILessonRepository
	mapper           *generated.LessonMapperImpl
}

func (uc *GetLessonQueryImpl) Call(ctx context.Context, meta metadata.RequestMetadata, request *course.GetLessonRequest) (*course.GetLessonResponse, error) {
	if request.LessonId == "" {
		return nil, fmt.Errorf("lesson_id is required")
	}

	lesson, err := uc.lessonRepository.GetById(ctx, &repositories.GetByIdParams{LessonID: request.LessonId})
	if err != nil {
		if err == sql.ErrNoRows {
			return nil, fmt.Errorf("lesson not found: %s", request.LessonId)
		}
		return nil, fmt.Errorf("failed to get lesson: %w", err)
	}

	return &course.GetLessonResponse{
		Lesson: uc.mapper.DbLessonToModel(lesson),
	}, nil
}

func (uc *GetLessonQueryImpl) GetLogger(meta *metadata.RequestMetadata, request *course.GetLessonRequest) *slog.Logger {
	if meta == nil || request == nil {
		return uc.logger
	}

	return uc.logger.With(
		"userId", meta.User.UserId,
		"lesson_id", request.LessonId,
	)
}
