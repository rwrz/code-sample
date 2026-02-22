package commands

import (
	"context"
	"fmt"
	"log/slog"

	"github.com/samber/do"

	"github.com/yodsoft/code-sample/backend/common/interfaces"
	"github.com/yodsoft/code-sample/backend/common/metadata"
	"github.com/yodsoft/code-sample/backend/course"
	"github.com/yodsoft/code-sample/backend/course/db/models"
	domainCommands "github.com/yodsoft/code-sample/backend/course/internal/domain/commands"
	"github.com/yodsoft/code-sample/backend/course/internal/domain/repositories"
	"github.com/yodsoft/code-sample/backend/course/internal/mappers/generated"
)

// Constructor for the executor
func NewUpsertLessonCommandExecutor(di *do.Injector) domainCommands.IUpsertLessonCommandExecutor {
	return interfaces.NewUCExecutor(do.MustInvoke[domainCommands.IUpsertLessonCommand](di))
}

// Constructor for the command
func NewUpsertLessonCommand(di *do.Injector) (domainCommands.IUpsertLessonCommand, error) {
	return &UpsertLessonCommandImpl{
		logger:           do.MustInvoke[*slog.Logger](di).With("use_case", "IUpsertLessonCommand"),
		lessonRepository: do.MustInvoke[repositories.ILessonRepository](di),
		mapper:           &generated.LessonMapperImpl{},
	}, nil
}

// Implementation of the command
type UpsertLessonCommandImpl struct {
	interfaces.BaseUseCase[*course.UpsertLessonRequest]
	logger           *slog.Logger
	lessonRepository repositories.ILessonRepository
	mapper           *generated.LessonMapperImpl
}

func (uc *UpsertLessonCommandImpl) Call(ctx context.Context, meta metadata.RequestMetadata, request *course.UpsertLessonRequest) (*course.UpsertLessonResponse, error) {
	if request.Name == "" {
		return nil, fmt.Errorf("name is required")
	}

	lesson := &models.Lesson{
		Name:        request.Name,
		Description: request.Description,
	}

	if request.Id != nil {
		lesson.ID = *request.Id
	}

	if err := uc.lessonRepository.Upsert(ctx, lesson); err != nil {
		return nil, fmt.Errorf("failed to upsert lesson: %w", err)
	}

	// Re-fetch to get the full entity with DB defaults
	fetched, err := uc.lessonRepository.GetById(ctx, &repositories.GetByIdParams{LessonID: lesson.ID})
	if err != nil {
		return nil, fmt.Errorf("failed to fetch upserted lesson: %w", err)
	}

	return &course.UpsertLessonResponse{
		Lesson: uc.mapper.DbLessonToModel(fetched),
	}, nil
}

func (uc *UpsertLessonCommandImpl) GetLogger(meta *metadata.RequestMetadata, request *course.UpsertLessonRequest) *slog.Logger {
	if meta == nil || request == nil {
		return uc.logger
	}

	return uc.logger.With(
		"userId", meta.User.UserId,
		"lesson_id", request.Id,
	)
}
