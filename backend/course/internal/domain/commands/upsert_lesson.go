package commands

import (
	"github.com/yodsoft/code-sample/backend/common/interfaces"
	"github.com/yodsoft/code-sample/backend/course"
)

type IUpsertLessonCommandExecutor interface {
	interfaces.UseCaseExecutor[*course.UpsertLessonRequest, *course.UpsertLessonResponse]
}

type IUpsertLessonCommand interface {
	interfaces.UseCase[*course.UpsertLessonRequest, *course.UpsertLessonResponse]
}
