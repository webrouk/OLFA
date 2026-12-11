import { Body, Controller, Get, HttpCode, Module, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiProperty, ApiPropertyOptional, ApiTags } from '@nestjs/swagger';
import { IsIn, IsOptional, IsString, IsUUID, MaxLength } from 'class-validator';
import { AuthAdmin, CurrentAdmin, RequirePermissions } from '../../common/http';
import { FLAG_KINDS } from '../../domain/automation';
import { MatchingModule } from '../matching/matching.module';
import { AccountRulesService, CompatRoundsService, SuggestionsService } from './automation.service';

class FlagsQuery {
  @ApiPropertyOptional({ enum: ['OPEN', 'CONFIRMED', 'DISMISSED'] }) @IsOptional() @IsIn(['OPEN', 'CONFIRMED', 'DISMISSED']) status?: string;
  @ApiPropertyOptional({ enum: FLAG_KINDS }) @IsOptional() @IsIn(FLAG_KINDS as unknown as string[]) kind?: string;
  @ApiPropertyOptional() @IsOptional() @IsUUID() cursor?: string;
}

class ResolveFlagDto {
  @ApiProperty({ enum: ['CONFIRMED', 'DISMISSED'] }) @IsIn(['CONFIRMED', 'DISMISSED']) decision: 'CONFIRMED' | 'DISMISSED';
  @ApiPropertyOptional() @IsOptional() @IsString() @MaxLength(300) note?: string;
}

@ApiTags('admin')
@ApiBearerAuth()
@Controller('v1/admin/automation')
export class AdminAutomationController {
  constructor(private readonly accounts: AccountRulesService) {}

  /** Rules in force, open flags by kind, dormant members, picks prepared, repeats held back. */
  @RequirePermissions('reports.manage') @Get()
  overview() {
    return this.accounts.overview();
  }

  @RequirePermissions('reports.manage') @Get('flags')
  flags(@Query() q: FlagsQuery) {
    return this.accounts.list(q.status ?? 'OPEN', q.kind, q.cursor);
  }

  /** CONFIRMED keeps what the rule did (ban / suspend from the member page if needed); DISMISSED undoes an automatic hide. */
  @RequirePermissions('reports.manage') @Post('flags/:id/resolve') @HttpCode(200)
  resolve(@CurrentAdmin() a: AuthAdmin, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ResolveFlagDto) {
    return this.accounts.resolve(a.id, id, dto.decision, dto.note);
  }
}

@Module({
  imports: [MatchingModule],
  controllers: [AdminAutomationController],
  providers: [SuggestionsService, AccountRulesService, CompatRoundsService],
})
export class AutomationModule {}
