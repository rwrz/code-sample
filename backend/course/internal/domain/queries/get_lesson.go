package queries

import (
	"github.com/yodsoft/code-sample/backend/common/interfaces"
	"github.com/yodsoft/code-sample/backend/course"
)

type IGetLessonQueryExecutor interface {
	interfaces.UseCaseExecutor[*course.GetLessonRequest, *course.GetLessonResponse]
}

type IGetLessonQuery interface {
	interfaces.UseCase[*course.GetLessonRequest, *course.GetLessonResponse]
}
